import { mediaApi } from './index';
import { applyChange, missingStatuses, type CategoryChange } from './library-view';
import type { MediaCategory } from './types';

/**
 * Saves one category edit for some titles. Picking a status the database lacks first creates the missing status
 * categories (all five, shared by both libraries, as iOS does), so the pick always lands in `media_category`.
 */
export async function saveCategoryChange(
  titles: { id: number; categoryIds: number[] }[],
  change: CategoryChange,
): Promise<MediaCategory[]> {
  let cats = await mediaApi.categories();
  if (change.status && missingStatuses(cats).includes(change.status)) {
    for (const name of missingStatuses(cats)) await mediaApi.createCategory(name, null);
    cats = await mediaApi.categories();
  }
  await Promise.all(
    titles.map((t) => mediaApi.setCategories([t.id], applyChange(t.categoryIds, cats, change))),
  );
  return cats;
}
