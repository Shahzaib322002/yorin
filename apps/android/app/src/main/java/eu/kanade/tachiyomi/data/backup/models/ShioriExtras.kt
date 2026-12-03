package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoIntegerType
import kotlinx.serialization.protobuf.ProtoNumber
import kotlinx.serialization.protobuf.ProtoType
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

/**
 * Media data Aniyomi has no field for. An absent field is its zero value, as in proto3.
 */
@Serializable
data class ShioriExtras(
    @ProtoNumber(F.EXTRAS_FORMAT_VERSION) val formatVersion: Int = 0,
    @ProtoNumber(F.EXTRAS_APP_ID) val appId: String = "",
    @ProtoNumber(F.EXTRAS_STREMIO_ADDONS) val stremioAddons: List<BackupStremioAddon> = emptyList(),
    @ProtoNumber(F.EXTRAS_MEDIA_SOURCE_REPOS) val mediaSourceRepos: List<BackupMediaSourceRepo> = emptyList(),
    @ProtoNumber(F.EXTRAS_SETTINGS) val settings: List<BackupMediaSetting> = emptyList(),
)

@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class BackupStremioAddon(
    @ProtoNumber(F.ADDON_TRANSPORT_URL) val transportUrl: String = "",
    @ProtoNumber(F.ADDON_MANIFEST_JSON) val manifestJson: String = "",
    @ProtoNumber(F.ADDON_POSITION) val position: Long = 0,
    // Always written, so readers defaulting it either way agree
    @EncodeDefault @ProtoNumber(F.ADDON_ENABLED) val enabled: Boolean = false,
    @ProtoNumber(F.ADDON_ADDED_AT) val addedAt: Long = 0,
)

/** @property kind `shiori` for our signed format, `zangetsu` for Zangetsu-format repos. */
@Serializable
data class BackupMediaSourceRepo(
    @ProtoNumber(F.REPO_URL) val url: String = "",
    @ProtoNumber(F.REPO_NAME) val name: String = "",
    @ProtoNumber(F.REPO_KIND) val kind: String = "",
    @ProtoNumber(F.REPO_SIGNING_KEY) val signingKey: String? = null,
)

/** A media setting; exactly one value field is set, which also gives its type. */
@Serializable
data class BackupMediaSetting(
    @ProtoNumber(F.SETTING_KEY) val key: String = "",
    @ProtoNumber(F.SETTING_BOOL) val bool: Boolean? = null,
    @ProtoNumber(F.SETTING_SINT64) @ProtoType(ProtoIntegerType.SIGNED) val sint64: Long? = null,
    @ProtoNumber(F.SETTING_DOUBLE) val double: Double? = null,
    @ProtoNumber(F.SETTING_STRING) val string: String? = null,
    @ProtoNumber(F.SETTING_STRINGS) val strings: List<String> = emptyList(),
)
