/** Explains a repository link an "Add a repository" field can't use, so adding never fails silently. */

import { errorText, isApiError } from '$lib/api/errors';

export type RepoField = 'manga' | 'media' | 'plugins';

/**
 * `aniyomi`: Aniyomi anime extensions (Android code, which Yorin doesn't run). `mihon`: Mihon manga extensions
 * (Android code, run here through a Suwayomi server). `unusable`: anything else. (Aidoku source lists add like Yorin
 * repositories.)
 */
export type RepoLinkKind = 'aniyomi' | 'mihon' | 'unusable';

/**
 * What the address alone shows, before anything is fetched: an Aniyomi repository (an `index.pb` index, or a
 * code-hosting repository named after Aniyomi). Null when the link has to be fetched to tell.
 */
export function repoLinkKind(link: string): RepoLinkKind | null {
  let path: string;
  try {
    path = new URL(link.trim()).pathname.toLowerCase();
  } catch {
    return null;
  }
  if (path.endsWith('/index.pb')) return 'aniyomi';
  const parts = path.split('/').filter(Boolean);
  if (parts[1]?.includes('aniyomi')) return 'aniyomi';
  return null;
}

/**
 * Why a link failed to add, from its address and the core's error text. In the manga field an `index.min.json` or
 * `repo.json` is a Mihon repository (an array): this app's JavaScript repositories use `index.json`, and Aidoku source
 * lists (an object with sources) add fine. Another object at the top is unusable.
 */
export function failedRepoLinkKind(link: string, field: RepoField, error = ''): RepoLinkKind {
  const kind = repoLinkKind(link);
  if (kind) return kind;
  if (field !== 'manga' || !/\/(index\.min|repo)\.json$/i.test(link.trim())) return 'unusable';
  if (/invalid type: map/.test(error)) return 'unusable';
  return 'mihon';
}

const HINTS: Record<RepoField, string> = {
  manga: 'Paste a Yorin extension repository (index.json) or an Aidoku source list.',
  media: 'Paste a media source repository (media.json or a Zangetsu index.json).',
  plugins: 'Paste a Nuvio manifest.json, a SkyStream repo.json or a bundle of repositories.',
};

/** The message shown under the field. */
export function repoLinkMessage(kind: RepoLinkKind, field: RepoField): string {
  switch (kind) {
    case 'aniyomi':
      return "This is an Aniyomi anime extension repository. Yorin can't run Aniyomi extensions. For anime, add Stremio add-ons or plugins in Sources.";
    case 'mihon':
      return 'This is a Mihon manga extension repository. Mihon extensions are Android apps: on this computer they run through a Suwayomi server. Connect one under Sources.';
    case 'unusable':
      return `This link isn't a repository Yorin can use. ${HINTS[field]}`;
  }
}

/**
 * The message for a failed add. A connection problem (timeout, no network) keeps its own message and has no kind;
 * an error status, a web page or unknown data is explained.
 */
export function explainRepoFailure(
  link: string,
  field: RepoField,
  error: unknown,
): { kind: RepoLinkKind | null; text: string } {
  const connection =
    isApiError(error) &&
    (error.kind === 'Timeout' || (error.kind === 'Network' && !/^HTTP \d+/.test(errorText(error))));
  if (connection) return { kind: null, text: errorText(error) };
  const kind = failedRepoLinkKind(link, field, errorText(error));
  return { kind, text: repoLinkMessage(kind, field) };
}
