// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package mihon.feature.media.aniyomi

import android.annotation.SuppressLint
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromByteArray
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNames
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber
import okio.Buffer
import okio.GzipSource
import okio.buffer

/** An Aniyomi extension repository ("store"): its index URL and the key its apks are signed with. */
data class AniyomiStore(
    val indexUrl: String,
    val name: String,
    val signingKey: String,
    val isLegacy: Boolean,
    val extensionListUrl: String?,
    /** The extensions, when the index itself carried them. */
    val extensions: List<AniyomiExtension.Available>? = null,
)

sealed interface AniyomiExtension {
    val name: String
    val pkgName: String
    val versionName: String
    val versionCode: Long
    val libVersion: Double

    data class Available(
        override val name: String,
        override val pkgName: String,
        override val versionName: String,
        override val versionCode: Long,
        override val libVersion: Double,
        val lang: String,
        val isNsfw: Boolean,
        val apkUrl: String,
        val iconUrl: String,
        val sources: List<Source>,
        val storeUrl: String,
        val storeName: String,
        val signingKey: String,
    ) : AniyomiExtension {
        data class Source(val id: Long, val name: String, val lang: String, val baseUrl: String)

        val isSupported: Boolean get() = AniyomiLibVersion.isSupported(libVersion)

        fun isNewerThan(installed: AniyomiExtension): Boolean =
            versionCode > installed.versionCode || libVersion > installed.libVersion
    }

    data class Installed(
        override val name: String,
        override val pkgName: String,
        override val versionName: String,
        override val versionCode: Long,
        override val libVersion: Double,
        val lang: String,
        val isNsfw: Boolean,
        val sources: List<eu.kanade.tachiyomi.animesource.AnimeSource>,
        val signatures: List<String>,
    ) : AniyomiExtension

    data class Untrusted(
        override val name: String,
        override val pkgName: String,
        override val versionName: String,
        override val versionCode: Long,
        override val libVersion: Double,
        val signatureHash: String,
    ) : AniyomiExtension
}

/** The extensions-lib versions Aniyomi loads: older ones call API this app doesn't have. */
object AniyomiLibVersion {
    val SUPPORTED = listOf(14.0, 16.0, 17.0)

    fun isSupported(version: Double?): Boolean = version != null && version in SUPPORTED

    /** `aniyomix.extensionLib` when set, else the major part of the version name (`14.12` → 14). */
    fun of(metadataLib: Int, versionName: String): Double? =
        metadataLib.takeUnless { it == 0 }?.toDouble() ?: versionName.substringBeforeLast('.').toDoubleOrNull()
}

class AniyomiIndexException(message: String) : Exception(message)

/**
 * Reads Aniyomi repository indexes: the legacy `index.min.json` (whose signing key is in the `repo.json` beside it),
 * `repo.json` itself, and the newer store index in JSON or protobuf (`index.pb`), possibly gzipped.
 */
class AniyomiStoreReader(
    private val fetch: suspend (String) -> ByteArray,
    private val json: Json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    },
    private val protoBuf: ProtoBuf = ProtoBuf,
) {

    /** The store at [indexUrl] with its extensions. Throws [AniyomiIndexException] when it isn't an anime index. */
    suspend fun read(indexUrl: String): AniyomiStore = read(indexUrl, fetch(indexUrl))

    suspend fun read(indexUrl: String, data: ByteArray): AniyomiStore {
        val store = readStore(indexUrl, gunzip(data))
        val extensions = store.extensions ?: extensions(store)
        // Manga (Mihon) repositories have the same shape; only the package names tell them apart
        if (extensions.isNotEmpty() && extensions.none { ANIME_PACKAGE in it.pkgName }) {
            throw AniyomiIndexException("This is a manga extension index, not an anime one")
        }
        return store.copy(extensions = extensions)
    }

    private suspend fun readStore(indexUrl: String, data: ByteArray): AniyomiStore {
        val network: BaseNetworkAnimeExtensionStore = when (data.firstOrNull()) {
            '['.code.toByte() -> {
                if (!indexUrl.endsWith("/index.min.json")) {
                    throw AniyomiIndexException("A legacy index must end in /index.min.json")
                }
                val repoUrl = indexUrl.removeSuffix("/index.min.json") + "/repo.json"
                val repo = decodeJson<NetworkLegacyAnimeExtensionRepo>(gunzip(fetch(repoUrl)))
                if (repo.indexV2 != null) return readStore(repo.indexV2, gunzip(fetch(repo.indexV2)))
                val store = repo.toStore(repoUrl)
                return store.copy(extensions = legacyExtensions(store, data))
            }
            '{'.code.toByte() -> try {
                decodeJson<NetworkLegacyAnimeExtensionRepo>(data)
            } catch (_: IllegalArgumentException) {
                decodeJson<NetworkAnimeExtensionStore>(data)
            }
            null -> throw AniyomiIndexException("The index is empty")
            else -> try {
                protoBuf.decodeFromByteArray<NetworkAnimeExtensionStore>(data)
            } catch (_: Exception) {
                throw AniyomiIndexException("Not an Aniyomi index")
            }
        }
        if (network is NetworkLegacyAnimeExtensionRepo && network.indexV2 != null) {
            return readStore(network.indexV2, gunzip(fetch(network.indexV2)))
        }
        return network.toStore(indexUrl)
    }

    private suspend fun extensions(store: AniyomiStore): List<AniyomiExtension.Available> = when {
        store.extensionListUrl != null -> {
            val data = gunzip(fetch(store.extensionListUrl))
            val list = if (data.firstOrNull() == '{'.code.toByte()) {
                decodeJson<NetworkAnimeExtensionStore.ExtensionList>(data)
            } else {
                protoBuf.decodeFromByteArray<NetworkAnimeExtensionStore.ExtensionList>(data)
            }
            list.toAvailable(store)
        }
        store.isLegacy -> {
            val base = store.indexUrl.removeSuffix("/repo.json")
            legacyExtensions(store, gunzip(fetch("$base/index.min.json")))
        }
        else -> emptyList()
    }

    private fun legacyExtensions(store: AniyomiStore, data: ByteArray): List<AniyomiExtension.Available> {
        val base = store.indexUrl.removeSuffix("/repo.json")
        return decodeJson<List<NetworkLegacyAnimeExtension>>(data).map { it.toAvailable(store, base) }
    }

    private inline fun <reified T> decodeJson(data: ByteArray): T = try {
        json.decodeFromString<T>(data.decodeToString())
    } catch (e: kotlinx.serialization.SerializationException) {
        throw IllegalArgumentException(e.message, e)
    }

    private fun BaseNetworkAnimeExtensionStore.toStore(indexUrl: String): AniyomiStore {
        val store = toExtensionStore(indexUrl)
        return if (this is NetworkAnimeExtensionStore && extensionList != null) {
            store.copy(extensions = extensionList.toAvailable(store))
        } else {
            store
        }
    }

    companion object {
        const val ANIME_PACKAGE = ".animeextension."

        fun gunzip(data: ByteArray): ByteArray {
            val isGzip = data.size > 2 && data[0] == 0x1f.toByte() && data[1] == 0x8b.toByte()
            if (!isGzip) return data
            return GzipSource(Buffer().write(data)).buffer().use { it.readByteArray() }
        }
    }
}

interface BaseNetworkAnimeExtensionStore {
    fun toExtensionStore(indexUrl: String): AniyomiStore
}

@SuppressLint("UnsafeOptInUsageError")
@Serializable
data class NetworkAnimeExtensionStore(
    @ProtoNumber(1) val name: String,
    @ProtoNumber(2) val badgeLabel: String,
    @ProtoNumber(3) val signingKey: String,
    @ProtoNumber(4) val contact: Contact,
    @ProtoNumber(101) val extensionList: ExtensionList? = null,
    @ProtoNumber(102) val extensionListUrl: String? = null,
) : BaseNetworkAnimeExtensionStore {
    @Serializable
    data class Contact(
        @ProtoNumber(1) val website: String,
        @ProtoNumber(2) val discord: String? = null,
    )

    @Serializable
    data class ExtensionList(@ProtoNumber(1) val extensions: List<Extension>)

    @Serializable
    data class Extension(
        @ProtoNumber(1) val name: String,
        @ProtoNumber(2) val packageName: String,
        @ProtoNumber(3) val resources: Resources,
        @ProtoNumber(4) val extensionLib: String,
        @ProtoNumber(5) val versionCode: Long,
        @ProtoNumber(6) val versionName: String,
        @ProtoNumber(7) val contentWarning: ContentWarning,
        @ProtoNumber(8) val isTorrent: Boolean = false,
        @ProtoNumber(9) val sources: List<Source>,
    )

    @Serializable
    data class Resources(
        @ProtoNumber(1) val apkUrl: String,
        @ProtoNumber(2) val iconUrl: String,
    )

    @Serializable
    data class Source(
        @ProtoNumber(1) val id: Long,
        @ProtoNumber(2) val name: String,
        @ProtoNumber(3) val language: String,
        @ProtoNumber(4) val homeUrl: String = "",
        @ProtoNumber(5) val mirrorUrls: List<String> = emptyList(),
        @ProtoNumber(6) val message: String? = null,
    )

    @Suppress("Unused")
    enum class ContentWarning {
        @ProtoNumber(0)
        @JsonNames("CONTENT_WARNING_UNSPECIFIED")
        UNSPECIFIED,

        @ProtoNumber(1)
        @JsonNames("CONTENT_WARNING_SAFE")
        SAFE,

        @ProtoNumber(2)
        @JsonNames("CONTENT_WARNING_MIXED")
        MIXED,

        @ProtoNumber(3)
        @JsonNames("CONTENT_WARNING_NSFW")
        NSFW,
    }

    override fun toExtensionStore(indexUrl: String) = AniyomiStore(
        indexUrl = indexUrl,
        name = name,
        signingKey = signingKey,
        isLegacy = false,
        extensionListUrl = extensionListUrl,
    )
}

fun NetworkAnimeExtensionStore.ExtensionList.toAvailable(store: AniyomiStore): List<AniyomiExtension.Available> =
    extensions.map { extension ->
        val lang = extension.sources.map { it.language }.toSet()
        AniyomiExtension.Available(
            name = extension.name,
            pkgName = extension.packageName,
            apkUrl = extension.resources.apkUrl,
            iconUrl = extension.resources.iconUrl,
            libVersion = extension.extensionLib.toDoubleOrNull() ?: 0.0,
            versionCode = extension.versionCode,
            versionName = extension.versionName,
            lang = if (lang.size == 1) lang.first() else "all",
            isNsfw = extension.contentWarning >= NetworkAnimeExtensionStore.ContentWarning.MIXED,
            sources = extension.sources.map {
                AniyomiExtension.Available.Source(it.id, it.name, it.language, it.homeUrl)
            },
            storeUrl = store.indexUrl,
            storeName = store.name,
            signingKey = store.signingKey,
        )
    }

@SuppressLint("UnsafeOptInUsageError")
@Serializable
data class NetworkLegacyAnimeExtension(
    val name: String,
    val pkg: String,
    val apk: String,
    val lang: String,
    val code: Long,
    val version: String,
    val nsfw: Int = 0,
    val sources: List<Source>? = null,
) {
    @Serializable
    data class Source(
        val id: Long,
        val lang: String,
        val name: String,
        val baseUrl: String = "",
    )

    fun toAvailable(store: AniyomiStore, storeBaseUrl: String) = AniyomiExtension.Available(
        name = name.substringAfter("Aniyomi: "),
        pkgName = pkg,
        apkUrl = "$storeBaseUrl/apk/$apk",
        iconUrl = "$storeBaseUrl/icon/$pkg.png",
        libVersion = version.substringBeforeLast('.').toDoubleOrNull() ?: 0.0,
        versionCode = code,
        versionName = version,
        lang = lang,
        isNsfw = nsfw == 1,
        sources = sources.orEmpty().map { AniyomiExtension.Available.Source(it.id, it.name, it.lang, it.baseUrl) },
        storeUrl = store.indexUrl,
        storeName = store.name,
        signingKey = store.signingKey,
    )
}

@SuppressLint("UnsafeOptInUsageError")
@Serializable
data class NetworkLegacyAnimeExtensionRepo(
    @SerialName("index_v2")
    val indexV2: String? = null,
    val meta: Meta,
) : BaseNetworkAnimeExtensionStore {
    @Serializable
    data class Meta(
        val name: String,
        val shortName: String? = null,
        val website: String = "",
        val signingKeyFingerprint: String,
    )

    override fun toExtensionStore(indexUrl: String) = AniyomiStore(
        indexUrl = indexUrl,
        name = meta.name,
        signingKey = meta.signingKeyFingerprint,
        isLegacy = true,
        extensionListUrl = null,
    )
}
