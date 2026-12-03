package yorin.account

import io.kotest.assertions.withClue
import io.kotest.matchers.ints.shouldBeGreaterThanOrEqual
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Test
import java.io.File

class MergeFixturesTest {

    /** `docs/sync-fixtures`, a copy of the monorepo's `contracts/fixtures/sync`. */
    private val file: File by lazy {
        generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
            .map { File(it, "docs/sync-fixtures/merge-cases.json") }
            .first { it.isFile }
    }

    @Test
    fun `every merge case of the contract`() {
        val cases = Json.parseToJsonElement(file.readText()).jsonObject["cases"] as JsonArray
        cases.size shouldBeGreaterThanOrEqual 14
        for (case in cases.map { it.jsonObject }) {
            val name = case["name"]!!.jsonPrimitive.content
            val table = SyncTable.of(case["table"]!!.jsonPrimitive.content)!!
            fun row(key: String) = (case[key] as? JsonObject)?.let { SyncRow.fromWire(table, it) }
            val got = if (Merge.replaces(row("local"), row("incoming")!!)) "incoming" else "local"
            withClue(name) { got shouldBe case["expect"]!!.jsonPrimitive.content }
        }
    }

    @Test
    fun `rows go back on the wire as they came`() {
        val wire = Json.parseToJsonElement(
            """{"item_key":"media:1:/a","unit_key":"ep:1:3","data":{"watched":true},
               "updated_at":"2026-12-01T10:00:00.12+00:00","deleted":false,"rev":42}""",
        ).jsonObject
        val row = SyncRow.fromWire(SyncTable.PROGRESS, wire)
        row.key shouldBe "media:1:/a\nep:1:3"
        row.toWire() shouldBe Json.parseToJsonElement(
            """{"item_key":"media:1:/a","unit_key":"ep:1:3","data":{"watched":true},
               "updated_at":"2026-12-01T10:00:00.120Z","deleted":false}""",
        )
    }
}
