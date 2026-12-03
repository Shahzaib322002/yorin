package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.coroutines.asFlow
import app.cash.sqldelight.coroutines.mapToList
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import shiori.domain.media.model.StremioAddon
import shiori.domain.media.repository.StremioAddonRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class StremioAddonRepositoryImpl(
    private val database: MediaDatabase,
) : StremioAddonRepository {

    override suspend fun getAll(): List<StremioAddon> {
        return database.stremio_addonQueries.getAll().awaitAsList().map { it.toDomain() }
    }

    override fun getAllAsFlow(): Flow<List<StremioAddon>> {
        return database.stremio_addonQueries.getAll().asFlow().mapToList(Dispatchers.IO)
            .map { rows -> rows.map { it.toDomain() } }
    }

    override suspend fun upsert(addon: StremioAddon) {
        database.stremio_addonQueries.upsert(
            transportUrl = addon.transportUrl,
            manifestJson = addon.manifestJson,
            position = addon.position,
            enabled = addon.enabled,
            addedAt = addon.addedAt,
        )
    }

    override suspend fun insertIfAbsent(addon: StremioAddon) {
        database.stremio_addonQueries.insertIfAbsent(
            transportUrl = addon.transportUrl,
            manifestJson = addon.manifestJson,
            position = addon.position,
            enabled = addon.enabled,
            addedAt = addon.addedAt,
        )
    }

    override suspend fun delete(transportUrl: String) {
        database.stremio_addonQueries.delete(transportUrl)
    }

    private fun Stremio_addon.toDomain() = StremioAddon(transport_url, manifest_json, position, enabled, added_at)
}
