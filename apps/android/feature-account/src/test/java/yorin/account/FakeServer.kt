package yorin.account

import app.cash.sqldelight.async.coroutines.awaitCreate
import app.cash.sqldelight.driver.jdbc.sqlite.JdbcSqliteDriver
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import yorin.account.db.AccountDatabase

/** A request as the fake server saw it. */
data class Seen(val method: String, val url: String, val headers: Map<String, String>, val body: JsonElement)

/** A scripted server: every request is recorded and answered by [handler] with (status, JSON text). */
class FakeServer(private val handler: (Seen) -> Pair<Int, String>) {
    val requests = mutableListOf<Seen>()

    val client: OkHttpClient = OkHttpClient.Builder()
        .addInterceptor(
            Interceptor { chain ->
                val req = chain.request()
                val text = req.body?.let { Buffer().also(it::writeTo).readUtf8() }.orEmpty()
                val seen = Seen(
                    req.method,
                    req.url.toString(),
                    req.headers.associate { it.first.lowercase() to it.second },
                    if (text.isBlank()) JsonNull else Json.parseToJsonElement(text),
                )
                synchronized(requests) { requests += seen }
                val (status, body) = handler(seen)
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(status)
                    .message("x")
                    .body(body.toResponseBody("application/json".toMediaType()))
                    .build()
            },
        )
        .build()

    fun api(now: () -> Long = { 1_000L }) = AccountApi(client, "https://x.supabase.co", "pk", now)
}

suspend fun inMemoryStore(): SyncStore {
    val driver = JdbcSqliteDriver(JdbcSqliteDriver.IN_MEMORY)
    AccountDatabase.Schema.awaitCreate(driver)
    return SyncStore(AccountDatabase(driver))
}
