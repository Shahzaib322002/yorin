package mihon.feature.media.ui

import io.kotest.matchers.shouldBe
import mihon.feature.media.ui.search.SearchScope
import mihon.feature.media.ui.search.SearchScopes
import org.junit.jupiter.api.Test

class SearchScopesTest {

    @Test
    fun `the tab opens on the current mode's scope`() {
        SearchScopes.default(MediaMode.MANGA) shouldBe SearchScope.MANGA
        SearchScopes.default(MediaMode.ANIME) shouldBe SearchScope.ANIME
        SearchScopes.default(MediaMode.MOVIES_TV) shouldBe SearchScope.MOVIES_TV
    }

    @Test
    fun `All searches manga and anime`() {
        SearchScopes.includesManga(SearchScope.ALL) shouldBe true
        SearchScopes.includesAnime(SearchScope.ALL) shouldBe true
        SearchScopes.includesManga(SearchScope.ANIME) shouldBe false
        SearchScopes.includesAnime(SearchScope.MOVIES_TV) shouldBe false
    }
}
