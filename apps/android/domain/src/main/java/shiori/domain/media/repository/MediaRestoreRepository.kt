package shiori.domain.media.repository

import shiori.domain.media.model.RestoredMedia

interface MediaRestoreRepository {

    /**
     * Merges [entries] into the library all together, so either every one of them is restored or none is.
     *
     * @return the id each entry has in the library, in order.
     */
    suspend fun restore(entries: List<RestoredMedia>): List<Long>
}
