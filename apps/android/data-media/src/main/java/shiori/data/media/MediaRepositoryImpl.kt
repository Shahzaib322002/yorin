package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import app.cash.sqldelight.coroutines.asFlow
import app.cash.sqldelight.coroutines.mapToList
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaMapping
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.model.Media as DomainMedia

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaRepositoryImpl(
    private val database: MediaDatabase,
) : MediaRepository {

    override suspend fun getById(id: Long): DomainMedia? {
        return database.mediaQueries.getById(id).awaitAsOneOrNull()?.toDomain()
    }

    override suspend fun getByUrlAndSourceId(url: String, sourceId: Long): DomainMedia? {
        return database.mediaQueries.getByUrlAndSourceId(url, sourceId).awaitAsOneOrNull()?.toDomain()
    }

    override suspend fun getFavorites(): List<DomainMedia> {
        return database.mediaQueries.getFavorites().awaitAsList().map { it.toDomain() }
    }

    override fun getFavoritesAsFlow(): Flow<List<DomainMedia>> {
        return database.mediaQueries.getFavorites().asFlow().mapToList(Dispatchers.IO)
            .map { rows -> rows.map { it.toDomain() } }
    }

    override suspend fun getWatchedNotInLibrary(): List<DomainMedia> {
        return database.mediaQueries.getWatchedNotInLibrary().awaitAsList().map { it.toDomain() }
    }

    override suspend fun getFavoritesPage(afterTitle: String, afterId: Long, limit: Long): List<DomainMedia> {
        return database.mediaQueries.getFavoritesPage(afterTitle, afterId, limit).awaitAsList().map { it.toDomain() }
    }

    override suspend fun getFavoriteIds(): List<Long> = database.mediaQueries.getFavoriteIds().awaitAsList()

    override suspend fun getWatchedNotInLibraryPage(afterId: Long, limit: Long): List<DomainMedia> {
        return database.mediaQueries.getWatchedNotInLibraryPage(afterId, limit).awaitAsList().map { it.toDomain() }
    }

    override suspend fun getWatchedNotInLibraryIds(): List<Long> =
        database.mediaQueries.getWatchedNotInLibraryIds().awaitAsList()

    override suspend fun insert(media: DomainMedia): Long {
        return database.mediaQueries.insert(
            kind = media.kind.value,
            sourceId = media.sourceId,
            url = media.url,
            title = media.title,
            description = media.description,
            genre = media.genre.toGenreText(),
            status = media.status,
            thumbnailUrl = media.thumbnailUrl,
            backgroundUrl = media.backgroundUrl,
            year = media.year?.toLong(),
            favorite = media.favorite,
            dateAdded = media.dateAdded,
            episodeFlags = media.episodeFlags,
            viewerFlags = media.viewerFlags,
            updateStrategy = media.updateStrategy,
            initialized = media.initialized,
            lastUpdate = media.lastUpdate,
            parentId = media.parentId,
            seasonNumber = media.seasonNumber,
            fetchType = media.fetchType,
            notes = media.notes,
        ).awaitAsOne()
    }

    override suspend fun update(media: DomainMedia) {
        database.mediaQueries.update(
            kind = media.kind.value,
            title = media.title,
            description = media.description,
            genre = media.genre.toGenreText(),
            status = media.status,
            thumbnailUrl = media.thumbnailUrl,
            backgroundUrl = media.backgroundUrl,
            year = media.year?.toLong(),
            favorite = media.favorite,
            dateAdded = media.dateAdded,
            episodeFlags = media.episodeFlags,
            viewerFlags = media.viewerFlags,
            updateStrategy = media.updateStrategy,
            initialized = media.initialized,
            lastUpdate = media.lastUpdate,
            parentId = media.parentId,
            seasonNumber = media.seasonNumber,
            fetchType = media.fetchType,
            notes = media.notes,
            id = media.id,
        )
    }

    override suspend fun moveSource(id: Long, sourceId: Long, url: String) {
        database.mediaQueries.moveSource(sourceId = sourceId, url = url, id = id)
    }

    override suspend fun setParent(id: Long, parentId: Long?) {
        database.mediaQueries.setParent(parentId = parentId, id = id)
    }

    override suspend fun delete(id: Long) {
        database.mediaQueries.delete(id)
    }

    override suspend fun getExternalIdsByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaExternalId>> {
        return database.media_external_idQueries.getByMediaIds(mediaIds)
            .awaitAsList()
            .map { MediaExternalId(it.media_id, it.provider, it.external_id) }
            .groupBy { it.mediaId }
    }

    override suspend fun upsertExternalId(externalId: MediaExternalId) {
        database.media_external_idQueries.upsert(
            mediaId = externalId.mediaId,
            provider = externalId.provider,
            externalId = externalId.externalId,
        )
    }

    override suspend fun getMappings(provider: String, catalogId: String): List<MediaMapping> {
        return database.media_mappingQueries.getByCatalogId(provider, catalogId)
            .awaitAsList()
            .map { MediaMapping(it.provider, it.catalog_id, it.source_id, it.url, it.updated_at) }
    }

    override suspend fun upsertMapping(mapping: MediaMapping) {
        database.media_mappingQueries.upsert(
            provider = mapping.provider,
            catalogId = mapping.catalogId,
            sourceId = mapping.sourceId,
            url = mapping.url,
            updatedAt = mapping.updatedAt,
        )
    }
}
