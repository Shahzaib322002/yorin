package shiori.domain.media.repository

import kotlinx.coroutines.flow.Flow
import shiori.domain.media.model.StremioAddon

interface StremioAddonRepository {

    suspend fun getAll(): List<StremioAddon>

    fun getAllAsFlow(): Flow<List<StremioAddon>>

    suspend fun upsert(addon: StremioAddon)

    /** Adds [addon] unless one with the same transport URL is installed. */
    suspend fun insertIfAbsent(addon: StremioAddon)

    suspend fun delete(transportUrl: String)
}
