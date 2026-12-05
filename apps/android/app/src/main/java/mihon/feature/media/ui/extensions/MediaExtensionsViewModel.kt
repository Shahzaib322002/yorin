package mihon.feature.media.ui.extensions

import android.content.Context
import androidx.compose.material3.SnackbarHostState
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.extension.model.InstallStep
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.browse.repos.RepositoryLinkError
import mihon.feature.media.aniyomi.AniyomiExtension
import mihon.feature.media.aniyomi.AniyomiExtensionManager
import mihon.feature.media.aniyomi.AniyomiExtensionSections
import mihon.feature.media.runtime.MediaRepoEntry
import mihon.feature.media.runtime.MediaRepoFormat
import mihon.feature.media.runtime.MediaRepoFormatException
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.ui.mediaErrorMessage
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR

/** Extensions & Add-ons and the Repositories screen: everything goes through [MediaSourceManager]. */
@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaExtensionsViewModel(
    private val context: Context,
    private val manager: MediaSourceManager,
    private val aniyomi: AniyomiExtensionManager,
) : ViewModel() {

    val snackbar = SnackbarHostState()

    private val query = MutableStateFlow("")
    private val busy = MutableStateFlow<Set<Long>>(emptySet())
    private val _refreshing = MutableStateFlow(false)
    val refreshing: StateFlow<Boolean> = _refreshing.asStateFlow()

    data class State(
        val loaded: Boolean = false,
        val sections: MediaExtensionSections = MediaExtensionSections(emptyList(), emptyList(), emptyList()),
        val busy: Set<Long> = emptySet(),
        val broken: List<MediaSourceManager.Broken> = emptyList(),
        val query: String = "",
        val anime: AniyomiExtensionSections = AniyomiExtensionSections(),
        val animeSteps: Map<String, InstallStep> = emptyMap(),
    )

    private val animeSections = combine(
        aniyomi.available,
        aniyomi.installed,
        aniyomi.untrusted,
        aniyomi.broken,
        query,
    ) { available, installed, untrusted, broken, query ->
        AniyomiExtensionSections.build(available.values, installed.values, untrusted.values, broken.values, query)
    }

    val state: StateFlow<State> = combine(
        combine(manager.available, manager.installed, manager.broken, ::Triple),
        busy,
        query,
        animeSections,
        aniyomi.installSteps,
    ) { (available, installed, broken), busy, query, anime, steps ->
        // Aniyomi sources are listed per extension in their own section
        val scripts = installed.orEmpty().mapValues { it.value.entry }
            .filterValues { it.format != MediaRepoFormat.ANIYOMI }
        State(
            loaded = installed != null,
            sections = MediaExtensionSections.build(available, scripts, query),
            busy = busy,
            broken = broken.values.toList(),
            query = query,
            anime = anime,
            animeSteps = steps,
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), State())

    val repositories = manager.repositories
    val repositoryErrors = manager.repositoryErrors

    init {
        refresh()
    }

    fun search(text: String) {
        query.value = text
    }

    fun refresh() {
        viewModelScope.launch {
            _refreshing.value = true
            runAction {
                manager.start()
                manager.refresh()
            }
            _refreshing.value = false
        }
    }

    fun install(entry: MediaRepoEntry) = withBusy(entry.sourceId) { manager.install(entry) }

    fun update(entry: MediaRepoEntry) = withBusy(entry.sourceId) { manager.install(entry) }

    fun updateAll(entries: List<MediaRepoEntry>) = entries.forEach(::update)

    fun uninstall(sourceId: Long) = withBusy(sourceId) { manager.uninstall(sourceId) }

    fun installAnime(extension: AniyomiExtension.Available) = aniyomi.install(extension)

    fun updateAllAnime(extensions: List<AniyomiExtension.Available>) = extensions.forEach(aniyomi::install)

    fun uninstallAnime(pkgName: String) = aniyomi.uninstall(pkgName)

    fun trustAnime(extension: AniyomiExtension.Untrusted) = aniyomi.trust(extension)

    /** Adds a repository; the manager tells our format and Zangetsu's apart. Returns false when [raw] was rejected. */
    fun addRepository(raw: String, onDone: (Boolean) -> Unit) {
        val check = MediaRepoInput.check(raw, manager.repositories.value.map { it.url })
        val url = when (check) {
            MediaRepoInput.Result.Invalid -> return message(MR.strings.media_repo_invalid).also { onDone(false) }
            MediaRepoInput.Result.Duplicate -> return message(MR.strings.media_repo_duplicate).also { onDone(false) }
            is MediaRepoInput.Result.Valid -> check.url
        }
        viewModelScope.launch {
            try {
                val index = manager.addRepository(url)
                val format = context.stringResource(formatLabel(index.format))
                snackbar.showSnackbar(
                    context.stringResource(MR.strings.media_repo_added, index.name, format, index.count),
                )
                onDone(true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val message = if (e is MediaRepoFormatException) {
                    mediaErrorMessage(context, e)
                } else {
                    RepositoryLinkError.message(context, e, MR.strings.repo_link_hint_media)
                }
                snackbar.showSnackbar(message)
                onDone(false)
            }
        }
    }

    fun removeRepository(url: String) {
        viewModelScope.launch { runAction { manager.removeRepository(url) } }
    }

    private fun message(res: dev.icerock.moko.resources.StringResource) {
        viewModelScope.launch { snackbar.showSnackbar(context.stringResource(res)) }
    }

    private fun withBusy(sourceId: Long, block: suspend () -> Unit) {
        if (sourceId in busy.value) return
        viewModelScope.launch {
            busy.update { it + sourceId }
            runAction(block)
            busy.update { it - sourceId }
        }
    }

    private suspend fun runAction(block: suspend () -> Unit) {
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            snackbar.showSnackbar(mediaErrorMessage(context, e))
        }
    }

    companion object {
        fun formatLabel(format: MediaRepoFormat?) = when (format) {
            MediaRepoFormat.ZANGETSU -> MR.strings.media_repo_format_zangetsu
            MediaRepoFormat.ANIYOMI -> MR.strings.media_repo_format_aniyomi
            else -> MR.strings.media_repo_format_shiori
        }
    }
}
