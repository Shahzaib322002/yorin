package mihon.feature.media.ui.library

import shiori.domain.media.model.MediaCategory
import shiori.domain.media.repository.MediaCategoryRepository

/** Create, rename, delete and reorder media categories, and set them on several titles at once. */
class MediaCategoryEditor(private val repository: MediaCategoryRepository) {

    enum class Result { OK, BLANK, EXISTS }

    suspend fun create(name: String): Result {
        val trimmed = name.trim()
        val check = validate(trimmed, repository.getAll(), except = null)
        if (check == Result.OK) repository.insert(trimmed, 0)
        return check
    }

    suspend fun rename(id: Long, name: String): Result {
        val trimmed = name.trim()
        val check = validate(trimmed, repository.getAll(), except = id)
        if (check == Result.OK) repository.rename(id, trimmed)
        return check
    }

    suspend fun delete(id: Long) = repository.delete(id)

    /** Moves [id] to [newIndex] in the current order and rewrites every category's position. */
    suspend fun move(id: Long, newIndex: Int) {
        val ids = repository.getAll().sortedBy { it.order }.map { it.id }.toMutableList()
        if (!ids.remove(id)) return
        ids.add(newIndex.coerceIn(0, ids.size), id)
        repository.reorder(ids)
    }

    /**
     * Applies the multi-select sheet: [checked] categories are added to every title, [unchecked] removed, and a
     * category left partly selected stays as each title had it.
     */
    suspend fun apply(mediaIds: List<Long>, checked: Set<Long>, unchecked: Set<Long>) {
        val current = repository.getByMediaIds(mediaIds)
        mediaIds.forEach { mediaId ->
            val own = current[mediaId].orEmpty().map { it.id }
            val next = merge(own, checked, unchecked)
            if (next.toSet() != own.toSet()) repository.setMediaCategories(mediaId, next)
        }
    }

    companion object {
        /** Blank or already used (ignoring case and the category being renamed) names are refused. */
        fun validate(name: String, existing: List<MediaCategory>, except: Long?): Result = when {
            name.isBlank() -> Result.BLANK
            existing.any { it.id != except && it.name.equals(name.trim(), ignoreCase = true) } -> Result.EXISTS
            else -> Result.OK
        }

        fun merge(own: List<Long>, checked: Set<Long>, unchecked: Set<Long>): List<Long> =
            (own.filterNot { it in unchecked } + checked).distinct()
    }
}
