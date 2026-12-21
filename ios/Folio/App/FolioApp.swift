import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { OrientationLock.mask }
}

@main
struct FolioApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = "dark"

    var body: some Scene {
        WindowGroup {
            Group {
                if model.isConnected { RootView() } else { ConnectView() }
            }
            .environment(model)
            .tint(Theme.accent)
            .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
            .onOpenURL { url in
                // folio://book/<id> from widgets
                if url.scheme == "folio", url.host == "book", let id = url.pathComponents.dropFirst().first, !id.isEmpty {
                    Task { await model.open(bookId: id) }
                }
            }
            .task { LiveActivityManager.shared.cleanupOrphans() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    var body: some View {
        @Bindable var model = model
        TabView {
            NavigationStack { HomeView() }.tabItem { Label("Home", systemImage: "house") }
            NavigationStack { LibraryView() }.tabItem { Label("Library", systemImage: "books.vertical") }
            NavigationStack { BooksView() }.tabItem { Label("My books", systemImage: "bookmark") }
            NavigationStack { StatsView() }.tabItem { Label("Stats", systemImage: "chart.bar") }
            NavigationStack { SettingsView() }.tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .task { await model.refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await model.refreshIfStale() } } }
        .fullScreenCover(item: $model.openBook, onDismiss: { Task { await model.refresh() } }) { req in
            ReaderContainer(book: req.book, forceRecap: req.forceRecap)
        }
    }
}
