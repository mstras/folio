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
    @ObservedObject private var audio = AudioEngine.shared
    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .bottom) {
            TabView {
                NavigationStack { HomeView() }.tabItem { Label("Home", systemImage: "house") }
                NavigationStack { LibraryView() }.tabItem { Label("Library", systemImage: "books.vertical") }
                NavigationStack { BooksView() }.tabItem { Label("My books", systemImage: "bookmark") }
                NavigationStack { StatsView() }.tabItem { Label("Stats", systemImage: "chart.bar") }
                NavigationStack { SettingsView() }.tabItem { Label("Settings", systemImage: "gearshape") }
            }
            if audio.isReady, let b = audio.book, model.openBook == nil {
                MiniAudioPlayer(book: b, engine: audio) { model.openBook = .init(book: b) }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: audio.isReady ? audio.book?.id : nil)
        .task { await model.refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await model.refreshIfStale() } } }
        .fullScreenCover(item: $model.openBook, onDismiss: { Task { await model.refresh() } }) { req in
            ReaderContainer(book: req.book, forceRecap: req.forceRecap)
        }
    }
}

private struct MiniAudioPlayer: View {
    let book: Book
    @ObservedObject var engine: AudioEngine
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    CoverView(path: book.coverUrl, title: book.title, author: book.authors)
                        .frame(width: 28, height: 40)
                        .shadow(radius: 0)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(subtitle).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { engine.toggle() } label: {
                Image(systemName: engine.playing ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(Theme.accent, in: Circle())
                    .foregroundStyle(.black)
            }
            .accessibilityLabel(engine.playing ? "Pause" : "Play")
            .sensoryFeedback(.impact(flexibility: .soft), trigger: engine.playing)
            Button { engine.reset() } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Stop audio")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    }

    private var subtitle: String {
        guard engine.duration > 0 else { return engine.loading ? "Loading…" : book.authors }
        let left = max(0, Int((engine.duration - engine.time) / 60))
        let rem = left >= 60 ? "\(left / 60)h \(left % 60)m left" : "\(left)m left"
        return engine.playing ? rem : "Paused · \(rem)"
    }
}
