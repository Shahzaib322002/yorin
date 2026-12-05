package mihon.feature.library

import dev.icerock.moko.resources.StringResource
import tachiyomi.i18n.MR

/** How the library shows its categories. */
enum class CategoryLayout(val title: StringResource) {
    /** A pinned row of category tabs above a swipeable page per category. */
    Tabs(MR.strings.library_category_layout_tabs),

    /** Every category one after another as a collapsible section. */
    Sections(MR.strings.library_category_layout_sections),

    /** A pinned header naming the category; swiping the grid moves between categories. */
    TitleOnly(MR.strings.library_category_layout_title_only),
}

object CategoryPaging {

    /** The categories not in [hidden]; all of them when every one is hidden, so the library never goes blank. */
    fun <T> visible(categories: List<T>, hidden: Set<Long>, id: (T) -> Long): List<T> {
        if (hidden.isEmpty()) return categories
        return categories.filter { id(it) !in hidden }.ifEmpty { categories }
    }

    /** [index] kept on one of [count] pages, e.g. after categories were hidden or removed. */
    fun clamp(index: Int, count: Int): Int = if (count <= 0) 0 else index.coerceIn(0, count - 1)

    fun next(index: Int, count: Int): Int = clamp(index + 1, count)

    fun previous(index: Int, count: Int): Int = clamp(index - 1, count)
}
