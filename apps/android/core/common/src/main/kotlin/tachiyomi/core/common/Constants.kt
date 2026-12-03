package tachiyomi.core.common

object Constants {
    const val URL_WEBSITE = "https://yorin.app"
    const val URL_HELP = "https://yorin.app/#faq"
    const val URL_HELP_UPCOMING = "https://yorin.app/#faq"
    const val URL_PRIVACY = "https://yorin.app/privacy"
    const val URL_DISCORD = "https://discord.gg/T8rUAeHfu2"
    const val URL_GITHUB = "https://github.com/yorinapp/yorin"

    // A community page that lists extension repositories. "Find repositories" only opens it; the app never
    // adds a repository by itself, the user still pastes the URL.
    const val URL_REPOSITORY_HUB = "https://github.com/harold0011/ext-index#repository-urls"

    const val MANGA_EXTRA = "manga"

    const val MAIN_ACTIVITY = "eu.kanade.tachiyomi.ui.main.MainActivity"

    // Shortcut actions
    const val SHORTCUT_LIBRARY = "eu.kanade.tachiyomi.SHOW_LIBRARY"
    const val SHORTCUT_MANGA = "eu.kanade.tachiyomi.SHOW_MANGA"
    const val SHORTCUT_UPDATES = "eu.kanade.tachiyomi.SHOW_RECENTLY_UPDATED"
    const val SHORTCUT_HISTORY = "eu.kanade.tachiyomi.SHOW_RECENTLY_READ"
    const val SHORTCUT_SOURCES = "eu.kanade.tachiyomi.SHOW_CATALOGUES"
    const val SHORTCUT_EXTENSIONS = "eu.kanade.tachiyomi.EXTENSIONS"
    const val SHORTCUT_DOWNLOADS = "eu.kanade.tachiyomi.SHOW_DOWNLOADS"
}
