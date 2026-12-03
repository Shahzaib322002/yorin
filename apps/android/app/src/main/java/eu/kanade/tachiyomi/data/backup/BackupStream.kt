package eu.kanade.tachiyomi.data.backup

import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupManga
import eu.kanade.tachiyomi.data.backup.models.LegacyAnimeBackup
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerializationException
import kotlinx.serialization.protobuf.ProtoBuf
import okio.Buffer
import okio.BufferedSink
import okio.BufferedSource
import java.io.IOException

/**
 * Writes the same bytes as encoding a whole [Backup], without holding all of its entries at once.
 */
class BackupWriter(
    private val sink: BufferedSink,
    private val parser: ProtoBuf,
) {
    var isEmpty = true
        private set

    fun writeEntry(entry: BackupManga) {
        val bytes = parser.encodeToByteArray(BackupManga.serializer(), entry)
        sink.writeVarint(ENTRY_TAG)
        sink.writeVarint(bytes.size.toLong())
        sink.write(bytes)
        isEmpty = false
    }

    fun writeAnimeEntry(entry: BackupAnime) {
        val bytes = parser.encodeToByteArray(BackupAnime.serializer(), entry)
        sink.writeVarint(ANIME_ENTRY_TAG)
        sink.writeVarint(bytes.size.toLong())
        sink.write(bytes)
        isEmpty = false
    }

    /**
     * Writes the other fields after the entries, as [metadata] without entries of its own.
     */
    fun writeMetadata(metadata: Backup) {
        val bytes = parser.encodeToByteArray(Backup.serializer(), metadata)
        sink.write(bytes)
        if (bytes.isNotEmpty()) isEmpty = false
    }
}

/**
 * Reads an encoded [Backup] one entry at a time. Every other field is set aside for [readMetadata], wherever it
 * appears.
 *
 * Malformed or truncated input throws an [IOException].
 */
class BackupReader(
    private val source: BufferedSource,
    private val parser: ProtoBuf,
) {
    private val metadata = Buffer()
    private var hasLegacyAnimeSources = false
    private var entryLength = NO_ENTRY

    /**
     * Moves to the next manga entry, which [readEntry] or [skipEntry] then consumes. Anime entries are skipped.
     *
     * @return false once the input is exhausted.
     */
    fun nextEntry(): Boolean {
        while (true) {
            when (nextEntryKind()) {
                EntryKind.MANGA -> return true
                EntryKind.ANIME -> skipEntry()
                null -> return false
            }
        }
    }

    /**
     * Moves to the next manga or anime entry, which [readEntry], [readAnimeEntry] or [skipEntry] then consumes.
     * Anime entries are never set aside for [readMetadata]. Anime in Aniyomi's old layout (field 3) count too:
     * nothing else writes that field.
     *
     * @return null once the input is exhausted.
     */
    fun nextEntryKind(): EntryKind? {
        check(entryLength == NO_ENTRY)
        while (!source.exhausted()) {
            val tag = source.readVarint()
            val fieldNumber = tag ushr 3
            val wireType = (tag and 0x7).toInt()
            if (fieldNumber == 0L) throw IOException("Invalid field number 0")

            if (tag == ENTRY_TAG || tag == ANIME_ENTRY_TAG || tag == LEGACY_ANIME_ENTRY_TAG) {
                entryLength = source.readLength()
                return if (tag == ENTRY_TAG) EntryKind.MANGA else EntryKind.ANIME
            }

            if (tag == LEGACY_ANIME_SOURCES_TAG) hasLegacyAnimeSources = true
            metadata.writeVarint(tag)
            when (wireType) {
                WIRE_TYPE_VARINT -> metadata.writeVarint(source.readVarint())
                WIRE_TYPE_FIXED64 -> metadata.write(source, 8)
                WIRE_TYPE_LENGTH_DELIMITED -> {
                    val length = source.readLength()
                    metadata.writeVarint(length)
                    metadata.write(source, length)
                }
                WIRE_TYPE_FIXED32 -> metadata.write(source, 4)
                else -> throw IOException("Unsupported wire type $wireType")
            }
        }
        return null
    }

    fun readEntry(): BackupManga = readEntry(BackupManga.serializer())

    /**
     * Decodes the entry as [deserializer], which can declare only the fields it needs so the rest are skipped.
     */
    fun <T> readEntry(deserializer: DeserializationStrategy<T>): T {
        val bytes = source.readByteArray(takeEntryLength())
        return decode(deserializer, bytes)
    }

    fun readAnimeEntry(): BackupAnime = readEntry(BackupAnime.serializer())

    fun skipEntry() {
        source.skip(takeEntryLength())
    }

    /**
     * Skips the remaining entries and decodes everything else as a [Backup] without manga or anime entries. The
     * anime categories and sources of Aniyomi's old layout are put in front of the current ones unless the backup
     * says it isn't legacy.
     */
    fun readMetadata(): Backup {
        if (entryLength != NO_ENTRY) skipEntry()
        while (nextEntryKind() != null) skipEntry()
        val bytes = metadata.readByteArray()
        return decode(Backup.serializer(), bytes).apply {
            // Aniyomi's own test: the old layout has anime sources at 103
            if (isLegacy == false || !hasLegacyAnimeSources) return@apply
            val legacy = decode(LegacyAnimeBackup.serializer(), bytes)
            backupAnimeCategories = legacy.backupAnimeCategories + backupAnimeCategories
            backupAnimeSources = legacy.backupAnimeSources + backupAnimeSources
        }
    }

    enum class EntryKind { MANGA, ANIME }

    private fun takeEntryLength(): Long {
        check(entryLength != NO_ENTRY)
        return entryLength.also { entryLength = NO_ENTRY }
    }

    private fun <T> decode(deserializer: DeserializationStrategy<T>, bytes: ByteArray): T {
        return try {
            parser.decodeFromByteArray(deserializer, bytes)
        } catch (e: SerializationException) {
            throw IOException(e)
        }
    }
}

private fun BufferedSource.readVarint(): Long {
    var result = 0L
    for (shift in 0 until Long.SIZE_BITS step 7) {
        val byte = readByte().toInt()
        result = result or ((byte and 0x7F).toLong() shl shift)
        if ((byte and 0x80) == 0) return result
    }
    throw IOException("Malformed varint")
}

private fun BufferedSource.readLength(): Long {
    val length = readVarint()
    if (length !in 0..Int.MAX_VALUE) throw IOException("Invalid length $length")
    return length
}

private fun BufferedSink.writeVarint(value: Long) {
    var remaining = value
    while ((remaining and 0x7FL.inv()) != 0L) {
        writeByte((remaining and 0x7F).toInt() or 0x80)
        remaining = remaining ushr 7
    }
    writeByte(remaining.toInt())
}

private const val WIRE_TYPE_VARINT = 0
private const val WIRE_TYPE_FIXED64 = 1
private const val WIRE_TYPE_LENGTH_DELIMITED = 2
private const val WIRE_TYPE_FIXED32 = 5

// Backup.backupManga is field 1, and each entry is length-delimited
private const val ENTRY_TAG = 1L shl 3 or WIRE_TYPE_LENGTH_DELIMITED.toLong()

// Backup.backupAnime, Aniyomi's field 501
private const val ANIME_ENTRY_TAG = 501L shl 3 or WIRE_TYPE_LENGTH_DELIMITED.toLong()

// The anime of Aniyomi's old layout
private const val LEGACY_ANIME_ENTRY_TAG = 3L shl 3 or WIRE_TYPE_LENGTH_DELIMITED.toLong()
private const val LEGACY_ANIME_SOURCES_TAG = 103L shl 3 or WIRE_TYPE_LENGTH_DELIMITED.toLong()

private const val NO_ENTRY = -1L
