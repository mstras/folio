package com.strasserco.folio

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoStories
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.Entry
import com.strasserco.folio.data.Source
import com.strasserco.folio.ui.AppViewModel
import com.strasserco.folio.ui.components.BookDetailSheet
import com.strasserco.folio.ui.components.MiniAudioPlayer
import com.strasserco.folio.ui.reader.AudioPlayerScreen
import com.strasserco.folio.ui.reader.ComicReaderScreen
import com.strasserco.folio.ui.reader.EpubReaderScreen
import com.strasserco.folio.ui.reader.PdfReaderScreen
import com.strasserco.folio.ui.screens.ConnectScreen
import com.strasserco.folio.ui.screens.HomeScreen
import com.strasserco.folio.ui.screens.LibraryScreen
import com.strasserco.folio.ui.screens.MyBooksScreen
import com.strasserco.folio.ui.screens.SearchScreen
import com.strasserco.folio.ui.screens.SettingsScreen
import com.strasserco.folio.ui.screens.StatsScreen
import com.strasserco.folio.ui.theme.FolioTheme

class MainActivity : ComponentActivity() {
    private val viewModel: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleDeepLink(intent)
        setContent {
            FolioTheme {
                FolioAppRoot(viewModel = viewModel)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleDeepLink(intent)
    }

    private fun handleDeepLink(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme == "folio" && uri.host == "book") {
            val id = uri.pathSegments.firstOrNull()?.takeIf { it.isNotBlank() } ?: return
            viewModel.openBookById(id)
        }
    }
}

private enum class MainTab(val label: String) {
    Home("Home"),
    Books("Books"),
    Search("Search"),
    Stats("Stats"),
    Settings("Settings"),
}

@Composable
private fun FolioAppRoot(viewModel: AppViewModel) {
    val state by viewModel.state.collectAsState()
    val audio by viewModel.audioEngine.state.collectAsState()
    val lifecycleOwner = LocalLifecycleOwner.current

    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) viewModel.refreshIfStale()
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    val api = state.api
    if (api == null) {
        ConnectScreen(
            localSummary = viewModel.localSummary(),
            onUseOnDevice = { viewModel.useOnDevice() },
            onProbeServer = { viewModel.probeServer(it) },
            onConnectServer = { url, pw -> viewModel.connectServer(url, pw) },
        )
        return
    }

    // Full-screen reader overlay
    val activeBook = state.activeBook
    if (activeBook != null) {
        when (activeBook.format.lowercase()) {
            "pdf" -> PdfReaderScreen(api = api, book = activeBook, onClose = { viewModel.closeBook() })
            "cbz", "cbr" -> ComicReaderScreen(api = api, book = activeBook, onClose = { viewModel.closeBook() })
            "audio" -> AudioPlayerScreen(
                api = api,
                book = activeBook,
                audioEngine = viewModel.audioEngine,
                cacheGeneration = state.cacheGeneration,
                onMinimize = { viewModel.closeBook() },
            )
            else -> EpubReaderScreen(api = api, book = activeBook, onClose = { viewModel.closeBook() })
        }
        return
    }

    var currentTab by remember { mutableStateOf(MainTab.Home) }
    var browsingSource by remember { mutableStateOf<Pair<Source, String?>?>(null) }
    var detailBook by remember { mutableStateOf<Book?>(null) }
    var detailEntry by remember { mutableStateOf<Entry?>(null) }
    var openAddLibraryFlag by remember { mutableStateOf(false) }
    var refreshCounter by remember { mutableIntStateOf(0) }

    Scaffold(
        bottomBar = {
            Column {
                MiniAudioPlayer(
                    audio = audio,
                    api = api,
                    cacheGeneration = state.cacheGeneration,
                    onOpenPlayer = { audio.book?.let { viewModel.openBook(it) } },
                    onTogglePlay = { viewModel.audioEngine.togglePlayPause() },
                    onClose = { viewModel.audioEngine.reset() },
                )
                NavigationBar {
                    NavigationBarItem(
                        selected = currentTab == MainTab.Home && browsingSource == null,
                        onClick = { browsingSource = null; currentTab = MainTab.Home },
                        icon = { Icon(Icons.Default.Home, null) },
                        label = { Text("Home") },
                    )
                    NavigationBarItem(
                        selected = currentTab == MainTab.Books && browsingSource == null,
                        onClick = { browsingSource = null; currentTab = MainTab.Books },
                        icon = { Icon(Icons.Default.AutoStories, null) },
                        label = { Text("Books") },
                    )
                    NavigationBarItem(
                        selected = currentTab == MainTab.Search && browsingSource == null,
                        onClick = { browsingSource = null; currentTab = MainTab.Search },
                        icon = { Icon(Icons.Default.Search, null) },
                        label = { Text("Search") },
                    )
                    NavigationBarItem(
                        selected = currentTab == MainTab.Stats && browsingSource == null,
                        onClick = { browsingSource = null; currentTab = MainTab.Stats },
                        icon = { Icon(Icons.Default.BarChart, null) },
                        label = { Text("Stats") },
                    )
                    NavigationBarItem(
                        selected = currentTab == MainTab.Settings && browsingSource == null,
                        onClick = { browsingSource = null; currentTab = MainTab.Settings },
                        icon = { Icon(Icons.Default.Settings, null) },
                        label = { Text("Settings") },
                    )
                }
            }
        },
    ) { padding ->
        Box(modifier = Modifier.fillMaxSize().padding(padding)) {
            val activeSource = browsingSource
            if (activeSource != null) {
                LibraryScreen(
                    api = api,
                    cacheGeneration = state.cacheGeneration,
                    source = activeSource.first,
                    initialUrl = activeSource.second,
                    onBack = { browsingSource = null },
                    onSelectEntry = { detailEntry = it },
                )
            } else {
                when (currentTab) {
                    MainTab.Home -> HomeScreen(
                        state = state,
                        onRefresh = { force -> viewModel.refresh(force); refreshCounter++ },
                        onDismissError = { viewModel.clearError() },
                        onOpenBook = { viewModel.openBook(it) },
                        onSelectBook = { detailBook = it },
                        onSelectEntry = { detailEntry = it },
                        onOpenSource = { src, href -> browsingSource = src to href },
                        onAddLibrary = { openAddLibraryFlag = true; currentTab = MainTab.Settings },
                    )
                    MainTab.Books -> MyBooksScreen(
                        api = api,
                        cacheGeneration = state.cacheGeneration,
                        refreshKey = refreshCounter,
                        onSelectBook = { detailBook = it },
                    )
                    MainTab.Search -> SearchScreen(
                        api = api,
                        cacheGeneration = state.cacheGeneration,
                        onSelectEntry = { detailEntry = it },
                    )
                    MainTab.Stats -> StatsScreen(
                        api = api,
                        refreshKey = refreshCounter,
                    )
                    MainTab.Settings -> SettingsScreen(
                        api = api,
                        serverHostLabel = state.serverHostLabel,
                        sources = state.sources,
                        openAddLibraryImmediately = openAddLibraryFlag,
                        onConsumeAddLibraryFlag = { openAddLibraryFlag = false },
                        onRefresh = { viewModel.refresh(false); refreshCounter++ },
                        onMoveToServer = { url, pw, prog -> viewModel.moveToServer(url, pw, prog) },
                        onMoveToDevice = { prog -> viewModel.moveToDevice(prog) },
                        onSignOut = { viewModel.signOut() },
                    )
                }
            }
        }
    }

    if (detailBook != null || detailEntry != null) {
        BookDetailSheet(
            api = api,
            cacheGeneration = state.cacheGeneration,
            entry = detailEntry,
            book = detailBook,
            onDismiss = { detailBook = null; detailEntry = null },
            onOpenBook = { viewModel.openBook(it) },
            onPrepareEntry = { viewModel.prepareEntry(it) },
            onRefresh = { viewModel.refresh(false); refreshCounter++ },
        )
    }
}
