package mihon.feature.media.ui.library

import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.category.CategoryScreen
import eu.kanade.presentation.category.components.CategoryCreateDialog
import eu.kanade.presentation.category.components.CategoryDeleteDialog
import eu.kanade.presentation.category.components.CategoryRenameDialog
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.category.CategoryDialog
import eu.kanade.tachiyomi.ui.category.CategoryScreenState
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import shiori.domain.media.repository.MediaCategoryRepository
import tachiyomi.domain.category.model.Category
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaCategoriesViewModel(private val repository: MediaCategoryRepository) : ViewModel() {

    private val editor = MediaCategoryEditor(repository)
    private val _state = MutableStateFlow<CategoryScreenState>(CategoryScreenState.Loading)
    val state: StateFlow<CategoryScreenState> = _state.asStateFlow()

    /** The last refusal, shown once. */
    val errors = MutableStateFlow<MediaCategoryEditor.Result?>(null)

    init {
        reload()
    }

    private fun reload() {
        viewModelScope.launch {
            // The manga category list draws these; media categories have no "Default" system entry, so ids never clash.
            val categories = repository.getAll().sortedBy {
                it.order
            }.map { Category(it.id, it.name, it.order, it.flags) }
            _state.update { current ->
                CategoryScreenState.Success(categories, (current as? CategoryScreenState.Success)?.dialog)
            }
        }
    }

    private fun run(block: suspend () -> MediaCategoryEditor.Result?) {
        viewModelScope.launch {
            block()?.takeIf { it != MediaCategoryEditor.Result.OK }?.let { errors.value = it }
            reload()
        }
    }

    fun create(name: String) = run { editor.create(name) }

    fun rename(category: Category, name: String) = run { editor.rename(category.id, name) }

    fun delete(id: Long) = run {
        editor.delete(id)
        null
    }

    fun move(category: Category, newIndex: Int) = run {
        editor.move(category.id, newIndex)
        null
    }

    fun showDialog(dialog: CategoryDialog?) = _state.update {
        (it as? CategoryScreenState.Success)?.copy(dialog = dialog)
            ?: it
    }
}

/** Library › Edit categories in a media mode: the manga screen's list, dialogs and drag to reorder. */
class MediaCategoriesScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val viewModel = metroViewModel<MediaCategoriesViewModel>()
        val state by viewModel.state.collectAsStateWithLifecycle()
        val error by viewModel.errors.collectAsStateWithLifecycle()
        val exists = stringResource(MR.strings.media_category_exists)
        LaunchedEffect(error) {
            if (error == MediaCategoryEditor.Result.EXISTS) Toast.makeText(context, exists, Toast.LENGTH_SHORT).show()
            viewModel.errors.value = null
        }
        val success = state as? CategoryScreenState.Success
        if (success == null) {
            LoadingScreen()
            return
        }
        CategoryScreen(
            state = success,
            onClickCreate = { viewModel.showDialog(CategoryDialog.Create) },
            onClickRename = { viewModel.showDialog(CategoryDialog.Rename(it)) },
            onClickDelete = { viewModel.showDialog(CategoryDialog.Delete(it)) },
            onChangeOrder = viewModel::move,
            navigateUp = navigator::pop,
        )
        val names = success.categories.map { it.name }
        when (val dialog = success.dialog) {
            null -> Unit
            CategoryDialog.Create -> CategoryCreateDialog(
                onDismissRequest = { viewModel.showDialog(null) },
                onCreate = viewModel::create,
                categories = names,
            )
            is CategoryDialog.Rename -> CategoryRenameDialog(
                onDismissRequest = { viewModel.showDialog(null) },
                onRename = { viewModel.rename(dialog.category, it) },
                categories = names,
                category = dialog.category.name,
            )
            is CategoryDialog.Delete -> CategoryDeleteDialog(
                onDismissRequest = { viewModel.showDialog(null) },
                onDelete = { viewModel.delete(dialog.category.id) },
                category = dialog.category.name,
            )
        }
    }
}
