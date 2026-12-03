package yorin.account

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException

/**
 * The project's auth, REST and function endpoints (contracts/fixtures/sync/README.md). Every request carries
 * `apikey`; signed-in calls add the user's Bearer token.
 */
class AccountApi(
    private val client: OkHttpClient,
    val base: String = AccountConfig.URL,
    private val key: String = AccountConfig.KEY,
    private val now: () -> Long = System::currentTimeMillis,
) {

    private suspend fun send(
        method: String,
        path: String,
        token: String? = null,
        body: JsonElement? = null,
        prefer: String? = null,
    ): JsonElement = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(base.trimEnd('/') + path)
            .header("apikey", key)
            .header("Accept", "application/json")
            .apply {
                if (token != null) header("Authorization", "Bearer $token")
                if (prefer != null) header("Prefer", prefer)
                val payload = body?.toString()?.toRequestBody(JSON)
                method(method, payload ?: if (method == "GET" || method == "DELETE") null else "".toRequestBody(JSON))
            }
            .build()
        val response = try {
            client.newCall(request).execute()
        } catch (e: IOException) {
            throw AccountError.Network(e.message ?: "No connection")
        }
        response.use {
            val text = it.body.string()
            val json = if (text.isBlank()) {
                JsonNull
            } else {
                runCatching {
                    Json.parseToJsonElement(text)
                }.getOrDefault(JsonNull)
            }
            when (val code = it.code) {
                in 200..299 -> json
                401 -> throw AccountError.SignedOut()
                403 -> when (betaCode(json)) {
                    "beta_waitlist" -> throw AccountError.Waitlist()
                    "beta_blocked" -> throw AccountError.Blocked()
                    else -> throw AccountError.Api(code, message(json) ?: "The Yorin server refused this (HTTP $code)")
                }
                429, in 500..599 -> throw AccountError.Network(
                    "The Yorin server is busy (HTTP $code). Try again later.",
                )
                else -> throw AccountError.Api(code, message(json) ?: "The Yorin server refused this (HTTP $code)")
            }
        }
    }

    // Auth

    suspend fun exchangeCode(code: String, verifier: String): Session {
        val body = buildJsonObject {
            put("auth_code", code)
            put("code_verifier", verifier)
        }
        return Session.from(send("POST", "/auth/v1/token?grant_type=pkce", body = body).obj(), now())
    }

    /** A refused refresh token means signed out. */
    suspend fun refresh(refreshToken: String): Session {
        val body = buildJsonObject { put("refresh_token", refreshToken) }
        return try {
            Session.from(send("POST", "/auth/v1/token?grant_type=refresh_token", body = body).obj(), now())
        } catch (e: AccountError.Api) {
            if (e.status in setOf(400, 403, 404)) throw AccountError.SignedOut() else throw e
        }
    }

    /** A session the server already dropped counts as signed out. */
    suspend fun logout(accessToken: String) {
        try {
            send("POST", "/auth/v1/logout", accessToken)
        } catch (_: AccountError.SignedOut) {
        } catch (_: AccountError.Api) {
        }
    }

    /** The QR login's last step: this device's own session. */
    suspend fun verifyMagicLink(tokenHash: String): Session {
        val body = buildJsonObject {
            put("type", "magiclink")
            put("token_hash", tokenHash)
        }
        return Session.from(send("POST", "/auth/v1/verify", body = body).obj(), now())
    }

    // QR login

    private suspend fun deviceLogin(body: JsonObject, token: String? = null) =
        send("POST", "/functions/v1/device-login", token, body).obj()

    suspend fun qrStart(deviceName: String, platform: String): QrStart {
        val v = deviceLogin(
            buildJsonObject {
                put("action", "start")
                put("device_name", deviceName)
                put("platform", platform)
            },
        )
        val code = v.string("code")
        val pair = v.string("pair_code")
        if (code == null || pair == null) throw AccountError.Invalid("The server didn't start a login")
        return QrStart(code, pair, v.string("expires_at")?.let(IsoTime::parse) ?: (now() + QR_LIFETIME_MS))
    }

    /** One poll. A request the server no longer knows is expired. */
    suspend fun qrPoll(code: String): PollStatus {
        val v = try {
            deviceLogin(
                buildJsonObject {
                    put("action", "poll")
                    put("code", code)
                },
            )
        } catch (e: AccountError.Api) {
            if (e.status == 410) return PollStatus.Expired else throw e
        }
        return when (v.string("status")) {
            "approved" -> v.string("token_hash")?.let { PollStatus.Approved(it) } ?: PollStatus.Pending
            "expired" -> PollStatus.Expired
            else -> PollStatus.Pending
        }
    }

    /** One poll and, once approved, the magic-link exchange: a session when signed in. */
    suspend fun qrStep(code: String): Session? = when (val status = qrPoll(code)) {
        PollStatus.Pending -> null
        PollStatus.Expired -> throw AccountError.Expired("The code expired. Show a new one to try again.")
        is PollStatus.Approved -> verifyMagicLink(status.tokenHash)
    }

    /** The approving side: signs the device behind [code] in to this account. */
    suspend fun qrApprove(code: String, accessToken: String): Approved {
        val v = try {
            deviceLogin(
                buildJsonObject {
                    put("action", "approve")
                    put("code", code)
                },
                accessToken,
            )
        } catch (e: AccountError.Api) {
            throw when (e.status) {
                410 -> AccountError.Expired("That sign-in code expired.")
                409 -> AccountError.Invalid("That sign-in code was already used.")
                else -> e
            }
        }
        return Approved(
            v.string("device_name").orEmpty(),
            v.string("platform").orEmpty(),
            v.string("pair_code").orEmpty(),
        )
    }

    // Profile and devices

    suspend fun profile(token: String, userId: String): Profile {
        val v = send(
            "GET",
            "/rest/v1/profiles?user_id=eq.$userId&select=user_id,display_name,avatar_url,friend_code,share_activity",
            token,
        )
        val p = (v as? JsonArray)?.firstOrNull() as? JsonObject
            ?: throw AccountError.Invalid("Your profile isn't ready yet. Try again in a moment.")
        return Profile(
            userId = p.string("user_id").orEmpty(),
            displayName = p.string("display_name").orEmpty(),
            avatarUrl = p.string("avatar_url")?.takeIf(String::isNotEmpty),
            friendCode = p.string("friend_code").orEmpty(),
            shareActivity = p.bool("share_activity") ?: false,
        )
    }

    suspend fun updateProfile(
        token: String,
        userId: String,
        displayName: String? = null,
        shareActivity: Boolean? = null,
    ) {
        val body = buildJsonObject {
            if (displayName != null) put("display_name", Profile.cleanName(displayName))
            if (shareActivity != null) put("share_activity", shareActivity)
        }
        if (body.isEmpty()) return
        send("PATCH", "/rest/v1/profiles?user_id=eq.$userId", token, body, prefer = "return=minimal")
    }

    /** Registers this install (an upsert on its id) and marks it seen now. */
    suspend fun registerDevice(token: String, device: ThisDevice) {
        val body = buildJsonObject {
            put("id", device.id.lowercase())
            put("name", device.name)
            put("platform", device.platform)
            put("app_version", device.appVersion)
            put("last_seen", IsoTime.format(now()))
        }
        send("POST", "/rest/v1/devices", token, body, prefer = "resolution=merge-duplicates,return=minimal")
    }

    suspend fun devices(token: String): List<Device> =
        send("GET", "/rest/v1/devices?select=id,name,platform,app_version,last_seen&order=last_seen.desc", token)
            .objects()
            .mapNotNull { d ->
                Device(
                    id = d.string("id") ?: return@mapNotNull null,
                    name = d.string("name").orEmpty(),
                    platform = d.string("platform").orEmpty(),
                    appVersion = d.string("app_version").orEmpty(),
                    lastSeen = d.string("last_seen")?.let(IsoTime::parse) ?: 0,
                )
            }

    /** Forgets a device in the list (its sessions stay until they expire or sign out). */
    suspend fun removeDevice(token: String, id: String) {
        send("DELETE", "/rest/v1/devices?id=eq.${id.lowercase()}", token)
    }

    /** After each successful sync. */
    suspend fun touchDevice(token: String, id: String, appVersion: String) {
        val body = buildJsonObject {
            put("p_id", id.lowercase())
            put("p_app_version", appVersion)
        }
        send("POST", "/rest/v1/rpc/touch_device", token, body)
    }

    /** Everything the account holds, as JSON text. */
    suspend fun exportAccount(token: String): String {
        val v = send("GET", "/functions/v1/export-account", token)
        if (v is JsonNull) throw AccountError.Invalid("The export came back empty")
        return PRETTY.encodeToString(JsonElement.serializer(), v)
    }

    suspend fun deleteAccount(token: String) {
        send("POST", "/functions/v1/delete-account", token, buildJsonObject { put("confirm", "DELETE") })
    }

    // Sync

    /** One `sync_push` call (at most [PUSH_BATCH] rows). Returns how many rows the server took. */
    suspend fun syncPush(token: String, rows: List<SyncRow>): Long {
        require(rows.size <= PUSH_BATCH) { "at most $PUSH_BATCH rows per push" }
        val changes = buildJsonObject {
            SyncTable.entries.forEach { table ->
                put(table.wire, JsonArray(rows.filter { it.table == table }.map { it.toWire() }))
            }
        }
        val v = send("POST", "/rest/v1/rpc/sync_push", token, buildJsonObject { put("p_changes", changes) })
        return v.primitiveOrNull()?.longOrNull ?: 0
    }

    /** One `sync_pull` page after [cursor]. */
    suspend fun syncPull(token: String, cursor: Long): Pulled {
        val body = buildJsonObject {
            put("p_cursor", cursor)
            put("p_limit", PULL_LIMIT)
        }
        val v = send("POST", "/rest/v1/rpc/sync_pull", token, body).obj()
        val rows = SyncTable.entries.flatMap { table ->
            (v[table.wire] as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }.map { SyncRow.fromWire(table, it) }
        }
        val next = v["cursor"].primitiveOrNull()?.let { it.longOrNull ?: it.contentOrNull?.toLongOrNull() } ?: cursor
        return Pulled(
            rows = rows,
            cursor = maxOf(next, cursor),
            more = v.bool("more") ?: false,
            serverTime = v.string("server_time")?.let(IsoTime::parse),
        )
    }

    // Friends

    // Closed beta

    suspend fun betaStatus(token: String): BetaStatus =
        when (
            send(
                "POST",
                "/rest/v1/rpc/beta_status",
                token,
                JsonObject(emptyMap()),
            ).primitiveOrNull()?.contentOrNull
        ) {
            "approved" -> BetaStatus.APPROVED
            "blocked" -> BetaStatus.BLOCKED
            else -> BetaStatus.WAITLIST
        }

    /** Codes are matched without case, spaces or dashes. */
    suspend fun redeemInvite(token: String, code: String): Redeem {
        val clean = code.filter { it.isLetterOrDigit() && it.code < 128 }.uppercase()
        if (clean.length < 6) throw AccountError.Invalid("Enter the invite code you were given")
        val v = send("POST", "/rest/v1/rpc/redeem_invite", token, buildJsonObject { put("p_code", clean) })
        return when (v.primitiveOrNull()?.contentOrNull) {
            "approved" -> Redeem.APPROVED
            "expired" -> Redeem.EXPIRED
            "used_up" -> Redeem.USED_UP
            "blocked" -> Redeem.BLOCKED
            else -> Redeem.INVALID
        }
    }

    suspend fun requestFriend(token: String, code: String): FriendRequest {
        val clean = code.filter { it.isLetterOrDigit() && it.code < 128 }.uppercase()
        if (clean.length != 8) throw AccountError.Invalid("A friend code is 8 letters and digits")
        val v = send("POST", "/rest/v1/rpc/request_friend", token, buildJsonObject { put("p_code", clean) })
        return when (v.primitiveOrNull()?.contentOrNull) {
            "requested" -> FriendRequest.REQUESTED
            "accepted" -> FriendRequest.ACCEPTED
            "self" -> FriendRequest.SELF
            else -> FriendRequest.NOT_FOUND
        }
    }

    suspend fun friends(token: String): List<Friend> =
        send("POST", "/rest/v1/rpc/friend_list", token, JsonObject(emptyMap())).objects().map { f ->
            Friend(
                userId = f.string("user_id").orEmpty(),
                displayName = f.string("display_name").orEmpty(),
                avatarUrl = f.string("avatar_url")?.takeIf(String::isNotEmpty),
                status = f.string("status").orEmpty(),
                incoming = f.bool("incoming") ?: false,
                createdAt = f.string("created_at")?.let(IsoTime::parse) ?: 0,
            )
        }

    suspend fun acceptFriend(token: String, user: String) {
        send("POST", "/rest/v1/rpc/accept_friend", token, buildJsonObject { put("p_user", user) })
    }

    /** Removes a friend, or declines or withdraws a request. */
    suspend fun removeFriend(token: String, me: String, them: String) {
        send(
            "DELETE",
            "/rest/v1/friendships?or=(and(requester.eq.$me,addressee.eq.$them),and(requester.eq.$them,addressee.eq.$me))",
            token,
        )
    }

    suspend fun recommend(token: String, recipient: String, kind: String, item: SharedItem, note: String) {
        val body = buildJsonObject {
            put("recipient", recipient)
            put("kind", kind)
            put("item", item.toJson())
            put("note", note.trim().take(NOTE_MAX))
        }
        send("POST", "/rest/v1/recommendations", token, body, prefer = "return=minimal")
    }

    suspend fun inbox(token: String, me: String): List<Recommendation> =
        send(
            "GET",
            "/rest/v1/recommendations?recipient=eq.$me&order=created_at.desc&limit=50",
            token,
        ).objects().map { r ->
            Recommendation(
                id = r["id"].text().orEmpty(),
                sender = r.string("sender").orEmpty(),
                kind = r.string("kind").orEmpty(),
                item = SharedItem.from(r.obj("item")),
                note = r.string("note").orEmpty(),
                seen = r.bool("seen") ?: false,
                createdAt = r.string("created_at")?.let(IsoTime::parse) ?: 0,
            )
        }

    suspend fun markSeen(token: String, id: String) {
        send(
            "PATCH",
            "/rest/v1/recommendations?id=eq.$id",
            token,
            buildJsonObject { put("seen", true) },
            prefer = "return=minimal",
        )
    }

    suspend fun feed(token: String): List<Activity> =
        send("GET", "/rest/v1/activity?order=created_at.desc&limit=50", token).objects().map { a ->
            val item = a.obj("item")
            Activity(
                id = a["id"].text().orEmpty(),
                userId = a.string("user_id").orEmpty(),
                kind = a.string("kind").orEmpty(),
                item = SharedItem.from(item),
                itemKind = item?.string("kind"),
                createdAt = a.string("created_at")?.let(IsoTime::parse) ?: 0,
            )
        }

    /** Only while `share_activity` is on (the server refuses otherwise). */
    suspend fun postActivity(token: String, kind: String, itemKind: String, item: SharedItem) {
        val body = buildJsonObject {
            put("kind", kind)
            put("item", item.toJson(itemKind))
        }
        send("POST", "/rest/v1/activity", token, body, prefer = "return=minimal")
    }

    companion object {
        /** Rows per `sync_push` call (the server refuses more). */
        const val PUSH_BATCH = 2000

        /** Rows per table per `sync_pull` page. */
        const val PULL_LIMIT = 1000

        /** Poll every 2 s; the server's request lives 5 min. */
        const val QR_POLL_MS = 2_000L
        const val QR_LIFETIME_MS = 5 * 60_000L

        const val NOTE_MAX = 280

        private val JSON = "application/json".toMediaType()
        private val PRETTY = Json { prettyPrint = true }

        /** The message in GoTrue, PostgREST and function errors;a leading machine code (`quota_exceeded: this account …`) is dropped. */
        fun message(v: JsonElement): String? {
            val o = v as? JsonObject ?: return null
            return listOf("error_description", "msg", "message", "error")
                .firstNotNullOfOrNull { o.string(it)?.takeIf(String::isNotEmpty) }
                ?.let(::human)
        }

        private fun human(s: String): String {
            val code = s.substringBefore(": ", "")
            if (code.isEmpty() || !code.all { it in 'a'..'z' || it == '_' }) return s
            return s.substringAfter(": ").replaceFirstChar { it.uppercase() }
        }

        /** `beta_waitlist` / `beta_blocked` from a PostgREST error (`details`, or the start of `message`). */
        fun betaCode(v: JsonElement): String? {
            val o = v as? JsonObject ?: return null
            return listOf("details", "message").firstNotNullOfOrNull { k ->
                val s = o.string(k) ?: return@firstNotNullOfOrNull null
                listOf("beta_waitlist", "beta_blocked").firstOrNull { s.startsWith(it) }
            }
        }

        private fun JsonElement.obj(): JsonObject = this as? JsonObject ?: JsonObject(emptyMap())

        private fun JsonElement.objects(): List<JsonObject> = (this as? JsonArray).orEmpty().mapNotNull {
            it as? JsonObject
        }
    }
}
