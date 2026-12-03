/**
 * The English-titles key (`docs/english-titles.md`): NFKC, lowercase, everything but letters and digits to spaces,
 * spaces collapsed. Rust `yorin_track::titles::normalise`, iOS `TitleAliasRules.normalise`.
 */
export function normaliseTitle(title: string): string {
  return title
    .normalize('NFKC')
    .toLowerCase()
    .split(/[^\p{L}\p{N}]+/u)
    .filter(Boolean)
    .join(' ');
}

/** What can have an English title: manga and anime (movies and TV are already English). */
export type AliasKind = 'manga' | 'anime';
