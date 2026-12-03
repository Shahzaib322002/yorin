package mihon.feature.media.ui.library

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.repository.MediaCategoryRepository

class MediaCategoryEditorTest {

    private class FakeRepository : MediaCategoryRepository {
        val categories = mutableListOf<MediaCategory>()
        val assigned = mutableMapOf<Long, List<Long>>()
        var writes = 0
        private var nextId = 1L

        override suspend fun getAll() = categories.sortedBy { it.order }
        override suspend fun getByMediaIds(mediaIds: List<Long>) = mediaIds.associateWith { id ->
            assigned[id].orEmpty().mapNotNull { c -> categories.firstOrNull { it.id == c } }
        }
        override suspend fun insert(name: String, flags: Long): Long {
            val id = nextId++
            categories += MediaCategory(id, name, (categories.maxOfOrNull { it.order } ?: -1) + 1, flags)
            return id
        }
        override suspend fun setMediaCategories(mediaId: Long, categoryIds: List<Long>) {
            writes++
            assigned[mediaId] = categoryIds
        }
        override suspend fun rename(id: Long, name: String) {
            categories.replaceAll { if (it.id == id) it.copy(name = name) else it }
        }
        override suspend fun delete(id: Long) {
            categories.removeAll { it.id == id }
            assigned.replaceAll { _, ids -> ids - id }
        }
        override suspend fun reorder(ids: List<Long>) {
            categories.replaceAll { c -> c.copy(order = ids.indexOf(c.id).toLong()) }
        }
    }

    private val repo = FakeRepository()
    private val editor = MediaCategoryEditor(repo)
    private suspend fun names() = repo.getAll().map { it.name }

    @Test
    fun `create trims and refuses blank or duplicate names`() = runTest {
        editor.create("  Watching ") shouldBe MediaCategoryEditor.Result.OK
        editor.create("watching") shouldBe MediaCategoryEditor.Result.EXISTS
        editor.create("   ") shouldBe MediaCategoryEditor.Result.BLANK
        names() shouldContainExactly listOf("Watching")
    }

    @Test
    fun `rename keeps its own name allowed but not another's`() = runTest {
        editor.create("Watching")
        editor.create("Dropped")
        val id = repo.getAll().first().id
        editor.rename(id, "WATCHING") shouldBe MediaCategoryEditor.Result.OK
        editor.rename(id, "dropped") shouldBe MediaCategoryEditor.Result.EXISTS
        names() shouldContainExactly listOf("WATCHING", "Dropped")
    }

    @Test
    fun `move rewrites the order and delete removes assignments`() = runTest {
        listOf("A", "B", "C").forEach { editor.create(it) }
        val (a, _, c) = repo.getAll().map { it.id }
        editor.move(c, 0)
        names() shouldContainExactly listOf("C", "A", "B")
        editor.move(c, 99)
        names() shouldContainExactly listOf("A", "B", "C")
        repo.setMediaCategories(10, listOf(a, c))
        editor.delete(a)
        names() shouldContainExactly listOf("B", "C")
        repo.assigned[10] shouldBe listOf(c)
    }

    @Test
    fun `multi-select adds, removes and leaves partly set categories alone`() = runTest {
        listOf("A", "B", "C").forEach { editor.create(it) }
        val (a, b, c) = repo.getAll().map { it.id }
        repo.assigned[1] = listOf(a, b)
        repo.assigned[2] = listOf(b)
        repo.writes = 0
        editor.apply(listOf(1, 2), checked = setOf(c), unchecked = setOf(a))
        repo.assigned[1]!!.toSet() shouldBe setOf(b, c)
        repo.assigned[2]!!.toSet() shouldBe setOf(b, c)
        editor.apply(listOf(1, 2), checked = setOf(c), unchecked = emptySet())
        repo.writes shouldBe 2
    }
}
