package mihon.feature.browse.repos

import eu.kanade.tachiyomi.network.HttpException
import io.kotest.matchers.shouldBe
import kotlinx.serialization.SerializationException
import org.junit.jupiter.api.Test
import java.io.IOException
import java.net.UnknownHostException

class RepositoryLinkErrorTest {

    @Test
    fun `error statuses, web pages and unknown data are unusable links`() {
        RepositoryLinkError.isUnusableLink(HttpException(404)) shouldBe true
        RepositoryLinkError.isUnusableLink(SerializationException("Unexpected JSON token")) shouldBe true
        RepositoryLinkError.isUnusableLink(IllegalArgumentException("not a store")) shouldBe true
    }

    @Test
    fun `connection problems keep their own message`() {
        RepositoryLinkError.isUnusableLink(UnknownHostException("example.invalid")) shouldBe false
        RepositoryLinkError.isUnusableLink(IOException("timeout")) shouldBe false
    }
}
