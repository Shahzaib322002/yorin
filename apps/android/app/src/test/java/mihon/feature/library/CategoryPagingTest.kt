package mihon.feature.library

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class CategoryPagingTest {

    // Default (0), two stored categories and a smart one (negative ID)
    private val ids = listOf(0L, 1L, 2L, -5L)

    @Test
    fun `hidden categories are left out in order`() {
        CategoryPaging.visible(ids, setOf(0L, 2L)) { it } shouldContainExactly listOf(1L, -5L)
        CategoryPaging.visible(ids, emptySet()) { it } shouldContainExactly ids
    }

    @Test
    fun `hiding every category shows them all`() {
        CategoryPaging.visible(ids, ids.toSet()) { it } shouldContainExactly ids
    }

    @Test
    fun `next and previous stop at the ends`() {
        CategoryPaging.next(0, 3) shouldBe 1
        CategoryPaging.next(2, 3) shouldBe 2
        CategoryPaging.previous(1, 3) shouldBe 0
        CategoryPaging.previous(0, 3) shouldBe 0
    }

    @Test
    fun `clamp keeps the index on a page`() {
        CategoryPaging.clamp(5, 3) shouldBe 2
        CategoryPaging.clamp(-1, 3) shouldBe 0
        CategoryPaging.clamp(4, 0) shouldBe 0
    }
}
