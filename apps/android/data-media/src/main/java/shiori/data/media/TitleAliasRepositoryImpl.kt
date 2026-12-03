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
import shiori.domain.media.model.TitleAlias
import shiori.domain.media.repository.TitleAliasRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class TitleAliasRepositoryImpl(
    private val database: MediaDatabase,
) : TitleAliasRepository {

    override suspend fun getAll(): List<TitleAlias> {
        return database.title_aliasQueries.getAll().awaitAsList().map { it.toDomain() }
    }

    override fun getAllAsFlow(): Flow<List<TitleAlias>> {
        return database.title_aliasQueries.getAll().asFlow().mapToList(Dispatchers.IO)
            .map { rows -> rows.map { it.toDomain() } }
    }

    override suspend fun upsert(aliases: List<TitleAlias>) {
        if (aliases.isEmpty()) return
        database.transaction {
            aliases.forEach {
                database.title_aliasQueries.upsert(
                    titleKey = it.titleKey,
                    kind = it.kind,
                    english = it.english,
                    source = it.source,
                    remoteId = it.remoteId,
                    fetchedAt = it.fetchedAt,
                )
            }
        }
    }

    private fun Title_alias.toDomain() = TitleAlias(
        titleKey = title_key,
        kind = kind,
        english = english,
        source = source,
        remoteId = remote_id,
        fetchedAt = fetched_at,
    )
}
