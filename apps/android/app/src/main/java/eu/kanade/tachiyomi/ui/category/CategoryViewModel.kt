package eu.kanade.tachiyomi.ui.category

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.WhileSubscribed
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.core.metro.AppCoroutineScope
import mihon.feature.library.LibraryExtrasPreferences
import mihon.feature.library.SmartCategory
import mihon.feature.library.SmartCategoryPreferences
import mihon.feature.library.SmartRule
import tachiyomi.core.common.preference.getAndSet
import tachiyomi.domain.category.interactor.CreateCategoryWithName
import tachiyomi.domain.category.interactor.DeleteCategory
import tachiyomi.domain.category.interactor.GetCategories
import tachiyomi.domain.category.interactor.RenameCategory
import tachiyomi.domain.category.interactor.ReorderCategory
import tachiyomi.domain.category.model.Category
import tachiyomi.domain.source.service.SourceManager
import tachiyomi.i18n.MR
import kotlin.time.Duration.Companion.seconds

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class CategoryViewModel(
    @AppCoroutineScope private val appScope: CoroutineScope,
    private val getCategories: GetCategories,
    private val createCategoryWithName: CreateCategoryWithName,
    private val deleteCategory: DeleteCategory,
    private val reorderCategory: ReorderCategory,
    private val renameCategory: RenameCategory,
    private val smartCategories: SmartCategoryPreferences,
    private val extrasPreferences: LibraryExtrasPreferences,
    private val sourceManager: SourceManager,
) : ViewModel() {

    private val _events: Channel<CategoryEvent> = Channel()
    val events = _events.receiveAsFlow()

    private val dialog = MutableStateFlow<CategoryDialog?>(null)

    private val smart = combine(
        smartCategories.changes(),
        smartCategories.hideCoveredDefault.changes(),
        extrasPreferences.hiddenCategories.changes(),
    ) { categories, hideCoveredDefault, hiddenIds ->
        val sourceIds = categories.flatMap { it.rules }
            .filter { it.kind == SmartRule.Kind.SourceIs }
            .map { it.value }
            .distinct()
        SmartSection(
            categories = categories,
            sourceNames = sourceIds.associateWith { sourceManager.getOrStub(it).name },
            hideCoveredDefault = hideCoveredDefault,
            hiddenCategoryIds = hiddenIds.mapNotNullTo(HashSet()) { it.toLongOrNull() },
        )
    }

    val state: StateFlow<CategoryScreenState> = combine(
        getCategories.subscribe(),
        dialog,
        smart,
    ) { categories, dialog, smart ->
        CategoryScreenState.Success(
            categories = categories.filterNot(Category::isSystemCategory),
            dialog = dialog,
            smart = smart,
        )
    }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5.seconds), CategoryScreenState.Loading)

    fun createCategory(name: String) {
        viewModelScope.launch {
            when (createCategoryWithName.await(name)) {
                is CreateCategoryWithName.Result.InternalError -> _events.send(CategoryEvent.InternalError)
                else -> {}
            }
        }
    }

    fun deleteCategory(categoryId: Long) {
        viewModelScope.launch {
            // The deletion finishes even if the screen is left while it runs
            when (appScope.async { deleteCategory.await(categoryId = categoryId) }.await()) {
                is DeleteCategory.Result.InternalError -> _events.send(CategoryEvent.InternalError)
                else -> {}
            }
        }
    }

    fun changeOrder(category: Category, newIndex: Int) {
        viewModelScope.launch {
            when (reorderCategory.await(category, newIndex)) {
                is ReorderCategory.Result.InternalError -> _events.send(CategoryEvent.InternalError)
                else -> {}
            }
        }
    }

    fun renameCategory(category: Category, name: String) {
        viewModelScope.launch {
            when (renameCategory.await(category, name)) {
                is RenameCategory.Result.InternalError -> _events.send(CategoryEvent.InternalError)
                else -> {}
            }
        }
    }

    fun setSmartShown(category: SmartCategory, shown: Boolean) = smartCategories.setHidden(category.id, !shown)

    fun setCategoryShown(categoryId: Long, shown: Boolean) {
        val id = categoryId.toString()
        extrasPreferences.hiddenCategories.getAndSet { if (shown) it - id else it + id }
    }

    fun moveSmart(from: Int, to: Int) = smartCategories.move(from, to)

    fun setHideCoveredDefault(hide: Boolean) = smartCategories.hideCoveredDefault.set(hide)

    fun showDialog(dialog: CategoryDialog) {
        this.dialog.update { dialog }
    }

    fun dismissDialog() {
        dialog.update { null }
    }
}

sealed interface CategoryDialog {
    data object Create : CategoryDialog
    data class Rename(val category: Category) : CategoryDialog
    data class Delete(val category: Category) : CategoryDialog
}

sealed interface CategoryEvent {
    sealed class LocalizedMessage(val stringRes: StringResource) : CategoryEvent
    data object InternalError : LocalizedMessage(MR.strings.internal_error)
}

sealed interface CategoryScreenState {

    @Immutable
    data object Loading : CategoryScreenState

    @Immutable
    data class Success(
        val categories: List<Category>,
        val dialog: CategoryDialog? = null,
        /** The manga library's smart categories; null where there are none (media categories). */
        val smart: SmartSection? = null,
    ) : CategoryScreenState {

        val isEmpty: Boolean
            get() = categories.isEmpty()
    }
}

@Immutable
data class SmartSection(
    val categories: List<SmartCategory>,
    val sourceNames: Map<Long, String>,
    val hideCoveredDefault: Boolean,
    /** Stored categories, Default (0) included, left out of the library. */
    val hiddenCategoryIds: Set<Long> = emptySet(),
)
