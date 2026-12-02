package cc.neonteam.e1547.feature.diagnostics

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.core.logs.*
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.core.storage.GlobalSettings
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

/** Freeze the visible head, not an unbounded second copy of a capped source. */
class DiagnosticWindow {
    var entries: List<DiagnosticEntry> = emptyList()
        private set
    var head: Long? = null
        private set
    fun replace(value: List<DiagnosticEntry>) { entries = value }
    fun position(atNewest: Boolean) { if (atNewest) head = null else if (head == null) head = entries.lastOrNull()?.id }
    fun newest() { head = null }
    fun visible(levels: Set<DiagnosticLevel>, recording: DiagnosticLevel?, query: String): List<DiagnosticEntry> {
        val filtered = entries.asReversed().filter { it.level in levels && (recording == null || it.level >= recording) &&
            (query.isBlank() || it.text().contains(query, ignoreCase = true)) }
        val boundary = head ?: return filtered
        return filtered.filter { it.id <= boundary }.ifEmpty { filtered }
    }
}

data class DiagnosticsUiState(
    val entries: List<DiagnosticEntry> = emptyList(), val selected: Set<Long> = emptySet(),
    val file: DiagnosticFile? = null, val files: List<DiagnosticFile> = emptyList(),
    val levels: Set<DiagnosticLevel> = DiagnosticLevel.entries.toSet(), val query: String = "",
    val recording: DiagnosticLevel = DiagnosticLevel.INFO, val verbose: Boolean = false,
    val loading: Boolean = false, val loadingEarlier: Boolean = false, val hasEarlier: Boolean = false,
    val following: Boolean = true, val newEntries: Boolean = false, val working: Boolean = false,
    val failed: Boolean = false, val persistenceFailed: Boolean = false, val scrollRevision: Int = 0,
)

@HiltViewModel class DiagnosticsViewModel @Inject constructor(
    @ApplicationContext private val context: Context, private val preferences: GlobalPreferences,
) : ViewModel() {
    private val logs = AppLog.store
    private val window = DiagnosticWindow()
    private val mutable = MutableStateFlow(DiagnosticsUiState())
    val state = mutable.asStateFlow()
    private var sourceJob: Job? = null
    private var sourceRevision = 0
    private var start = 0L
    private var end = 0L
    private var exported: List<DiagnosticEntry>? = null
    init {
        viewModelScope.launch { logs.state.collect { value ->
            mutable.update { it.copy(recording = value.recording, persistenceFailed = value.persistenceFailed) }
            if (mutable.value.file == null) { window.replace(value.entries); render() }
        } }
        viewModelScope.launch { preferences.settings.collect { settings ->
            AppLog.setVerbose(settings.verboseLogs); mutable.update { it.copy(verbose = settings.verboseLogs) }; render()
        } }
    }
    private fun render() {
        mutable.update { state ->
            val entries = window.visible(state.levels, state.recording.takeIf { state.file == null }, state.query)
            state.copy(entries = entries, selected = state.selected.intersect(entries.map { it.id }.toSet()),
                following = window.head == null, newEntries = window.head?.let { head -> window.entries.lastOrNull()?.id?.let { it > head } } == true,
                hasEarlier = state.file != null && start > 0)
        }
    }
    fun position(atNewest: Boolean) { window.position(atNewest); render() }
    fun newest() { window.newest(); mutable.update { it.copy(scrollRevision = it.scrollRevision + 1) }; render() }
    fun query(value: String) { mutable.update { it.copy(query = value) }; render() }
    fun level(level: DiagnosticLevel, enabled: Boolean) {
        mutable.update { it.copy(levels = if (enabled) it.levels + level else it.levels - level) }; render()
    }
    fun select(id: Long) {
        window.position(false)
        mutable.update { it.copy(selected = if (id in it.selected) it.selected - id else it.selected + id) }; render()
    }
    fun toggleSelectAll() { window.position(false); mutable.update { it.copy(selected = toggleAvailableSelection(it.entries.map { row -> row.id }, it.selected)) }; render() }
    fun clearSelection() { mutable.update { it.copy(selected = emptySet()) } }
    fun clearError() { mutable.update { it.copy(failed = false) } }
    fun verbose(value: Boolean) = action { preferences.verboseLogs(value); AppLog.setVerbose(value) }
    fun loadFiles() = action {
        try { logs.flush() } catch (error: Exception) { if (error is CancellationException) throw error; mutable.update { it.copy(failed = true) } }
        val files = logs.files(); mutable.update { it.copy(files = files) }
    }
    fun source(file: DiagnosticFile?) {
        sourceJob?.cancel(); val revision = ++sourceRevision
        window.newest(); window.replace(emptyList()); start = 0; end = 0
        mutable.update { it.copy(file = file, selected = emptySet(), loading = file != null, loadingEarlier = false,
            scrollRevision = it.scrollRevision + 1, failed = false) }; render()
        if (file == null) { window.replace(logs.state.value.entries); render(); return }
        sourceJob = viewModelScope.launch {
            try {
                val first = logs.tail(file)
                if (sourceRevision != revision) return@launch
                start = first.start; end = first.end; window.replace(first.entries.takeLast(DiagnosticStore.TAIL_LIMIT))
                mutable.update { it.copy(loading = false) }; render()
                while (isActive) {
                    delay(2_000)
                    var progress: Boolean
                    do {
                        val page = logs.next(file, end)
                        ensureActive(); if (sourceRevision != revision) return@launch
                        progress = page.end > end
                        if (page.end < end) { start = page.start; window.replace(page.entries) }
                        else if (progress) {
                            val combined = window.entries + page.entries
                            window.replace(combined.takeLast(DiagnosticStore.TAIL_LIMIT))
                            if (combined.size > DiagnosticStore.TAIL_LIMIT) start = window.entries.firstOrNull()?.id ?: page.start
                        }
                        end = page.end; render()
                    } while (progress)
                }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (sourceRevision == revision) mutable.update { it.copy(loading = false, failed = true) }
            }
        }
    }
    fun earlier() {
        val file = mutable.value.file ?: return
        if (start == 0L || mutable.value.loadingEarlier) return
        val revision = sourceRevision; val before = start
        mutable.update { it.copy(loadingEarlier = true) }
        viewModelScope.launch {
            try {
                val page = logs.earlier(file, before)
                if (revision != sourceRevision || start != before) return@launch
                val existing = window.entries.map { it.id }.toSet()
                window.replace(page.entries.filterNot { it.id in existing } + window.entries); start = page.start; render()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (revision == sourceRevision) mutable.update { it.copy(failed = true) }
            } finally { if (revision == sourceRevision) mutable.update { it.copy(loadingEarlier = false) } }
        }
    }
    fun delete(files: List<DiagnosticFile>) = action {
        // The dialog supplies a fixed snapshot, including exactly the selected files.
        files.forEach { file ->
            try {
                logs.delete(file)
                if (mutable.value.file?.name == file.name) source(null)
            } catch (error: Exception) { if (error is CancellationException) throw error; mutable.update { it.copy(failed = true) } }
        }
        val remaining = logs.files(); mutable.update { it.copy(files = remaining) }
    }
    private fun visibleSelection(): List<DiagnosticEntry> = mutable.value.let { state ->
        if (state.selected.isEmpty()) state.entries else state.entries.filter { it.id in state.selected }
    }
    fun copy(label: String) {
        val entries = visibleSelection()
        action {
            val text = logs.copy(entries)
            context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(label, text))
        }
    }
    fun prepareExport() { exported = visibleSelection() }
    fun export(uri: Uri?) {
        val entries = exported; exported = null
        if (uri == null) return
        action {
            require(!entries.isNullOrEmpty())
            val bytes = logs.export(entries)
            withContext(Dispatchers.IO) { requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) } }
        }
    }
    private fun action(operation: suspend () -> Unit) {
        if (mutable.value.working) return
        mutable.update { it.copy(working = true, failed = false) }
        viewModelScope.launch {
        try { operation() } catch (error: Exception) { if (error is CancellationException) throw error; mutable.update { it.copy(failed = true) } }
        finally { mutable.update { it.copy(working = false) } }
    } }
}

@HiltViewModel class SupportSettingsViewModel @Inject constructor(private val preferences: GlobalPreferences) : ViewModel() {
    val settings = preferences.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    private val mutableError = MutableStateFlow(false)
    val failed = mutableError.asStateFlow()
    fun verbose(value: Boolean) = save { preferences.verboseLogs(value); AppLog.setVerbose(value) }
    fun developer(value: Boolean) = save { preferences.developerMode(value) }
    private fun save(operation: suspend () -> Unit) { viewModelScope.launch {
        try { operation(); mutableError.value = false } catch (error: Exception) { if (error is CancellationException) throw error; mutableError.value = true }
    } }
}
