package shiori.domain.media.repository

import kotlinx.coroutines.flow.Flow
import shiori.domain.media.model.TitleAlias

interface TitleAliasRepository {

    suspend fun getAll(): List<TitleAlias>

    fun getAllAsFlow(): Flow<List<TitleAlias>>

    suspend fun upsert(aliases: List<TitleAlias>)
}
