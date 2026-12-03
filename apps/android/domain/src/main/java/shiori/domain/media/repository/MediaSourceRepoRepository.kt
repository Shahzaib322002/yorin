package shiori.domain.media.repository

import shiori.domain.media.model.MediaSourceRepo

interface MediaSourceRepoRepository {

    suspend fun getAll(): List<MediaSourceRepo>

    suspend fun upsert(repo: MediaSourceRepo)

    /** Adds [repo] unless one with the same URL is added. */
    suspend fun insertIfAbsent(repo: MediaSourceRepo)

    suspend fun delete(url: String)
}
