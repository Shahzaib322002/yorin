package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.repository.MediaSourceRepoRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaSourceRepoRepositoryImpl(
    private val database: MediaDatabase,
) : MediaSourceRepoRepository {

    override suspend fun getAll(): List<MediaSourceRepo> {
        return database.media_source_repoQueries.getAll()
            .awaitAsList()
            .map { MediaSourceRepo(it.url, it.name, it.kind, it.signing_key) }
    }

    override suspend fun upsert(repo: MediaSourceRepo) {
        database.media_source_repoQueries.upsert(repo.url, repo.name, repo.kind, repo.signingKey)
    }

    override suspend fun insertIfAbsent(repo: MediaSourceRepo) {
        database.media_source_repoQueries.insertIfAbsent(repo.url, repo.name, repo.kind, repo.signingKey)
    }

    override suspend fun delete(url: String) {
        database.media_source_repoQueries.delete(url)
    }
}
