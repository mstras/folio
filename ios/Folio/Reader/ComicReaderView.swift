import SwiftUI

/// CBZ/CBR reader: swipe pages, fit to page/width/height, right-to-left for manga, spreads in landscape, page grid.
struct ComicReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    let book: Book
    @State private var pages: [ComicPage] = []
    @State private var error: String?
    @State private var index = 0          // index into `spreads`
    @State private var currentPage = 0    // actual 0-based page index, preserved across rotation
    @State private var prefs = ReaderPrefs.load()
    @State private var chrome = false
    @State private var showGrid = false
    @State private var session: SessionTracker?
    @State private var saveTask: Task<Void, Never>?

    /// Groups of page indices shown together. Landscape + "page" fit pairs pages after a solo cover.
    private var spreads: [[Int]] {
        let n = pages.count
        guard n > 0 else { return [] }
        let paired = vSize == .compact && prefs.comicFit == "page"
        guard paired else { return (0..<n).map { [$0] } }
        var out: [[Int]] = [[0]]; var i = 1
        while i < n { out.append(i + 1 < n ? [i, i + 1] : [i]); i += 2 }
        return out
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if pages.isEmpty {
                VStack(spacing: 14) { if let error { Text(error).foregroundStyle(.red).multilineTextAlignment(.center); Button("Close") { dismiss() } } else { ShelfLoader(size: 34); Text("Opening comic…").font(.footnote).foregroundStyle(.secondary) } }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(spreads.enumerated()), id: \.offset) { i, group in
                        spreadView(prefs.comicRTL ? group.reversed() : group).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .environment(\.layoutDirection, prefs.comicRTL ? .rightToLeft : .leftToRight)
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() } }
            }
            if chrome && !pages.isEmpty { overlay.transition(.opacity) }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!chrome)
        .sheet(isPresented: $showGrid) { grid }
        .task { await load() }
        .onChange(of: index) {
            if spreads.indices.contains(index), let first = spreads[index].first { currentPage = first }
            save()
        }
        .onChange(of: prefs) { _, p in p.save() }
        .onChange(of: vSize) {
            let target = currentPage
            DispatchQueue.main.async { index = spreads.firstIndex { $0.contains(target) } ?? 0 }
        }
        .onChange(of: prefs.comicFit) {
            let target = currentPage
            DispatchQueue.main.async { index = spreads.firstIndex { $0.contains(target) } ?? 0 }
        }
        .onDisappear { flushProgress(); session?.stop(); LiveActivityManager.shared.end() }
    }

    @ViewBuilder private func spreadView(_ group: [Int]) -> some View {
        let imgs = HStack(spacing: 0) { ForEach(group, id: \.self) { ComicImage(page: pages[$0], fit: prefs.comicFit) } }
        switch prefs.comicFit {
        case "width": ScrollView(.vertical, showsIndicators: false) { imgs }
        case "height": ScrollView(.horizontal, showsIndicators: false) { imgs.frame(maxHeight: .infinity) }
        default: imgs.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var overlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }.accessibilityLabel("Close")
                Button { showGrid = true } label: { Image(systemName: "square.grid.3x3").frame(width: 40, height: 40) }.accessibilityLabel("All pages")
                Spacer()
                Text(book.title).font(Theme.display(15)).lineLimit(1)
                Spacer()
                Menu {
                    Picker("Fit", selection: $prefs.comicFit) { Text("Fit page").tag("page"); Text("Fit width").tag("width"); Text("Fit height").tag("height") }
                    Toggle("Right to left (manga)", isOn: $prefs.comicRTL)
                } label: { Image(systemName: "rectangle.portrait.arrowtriangle.2.outward").frame(width: 40, height: 40) }.accessibilityLabel("Page layout")
            }.padding(.horizontal, 8).padding(.vertical, 6).background(.bar)
            Spacer()
            HStack {
                Text(pageLabel).font(.caption.monospacedDigit()).frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { Double(index) }, set: { index = min(max(0, Int($0.rounded())), max(spreads.count - 1, 0)) }), in: 0...Double(max(spreads.count - 1, 1)), step: 1)
                    .disabled(spreads.count <= 1)
                    .environment(\.layoutDirection, prefs.comicRTL ? .rightToLeft : .leftToRight)
            }.padding(16).background(.bar)
        }
    }
    private var pageLabel: String { guard spreads.indices.contains(index) else { return "" }; return spreads[index].map { "\($0 + 1)" }.joined(separator: "–") + " of \(pages.count)" }

    private var grid: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                    ForEach(pages) { p in
                        Button { currentPage = p.index; index = spreads.firstIndex { $0.contains(p.index) } ?? 0; showGrid = false } label: {
                            VStack(spacing: 4) { ComicImage(page: p, fit: "page").frame(height: 140).clipShape(RoundedRectangle(cornerRadius: 6)); Text("\(p.index + 1)").font(.caption2).foregroundStyle(.secondary) }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }.navigationTitle("All pages").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        do {
            let r: PagesResponse = try await api.send("/api/books/\(book.id)/pages")
            pages = r.pages
            let start = min(max(0, Int(book.progress.locator) ?? 0), max(r.count - 1, 0))
            currentPage = start
            index = spreads.firstIndex { $0.contains(start) } ?? 0
            let s = SessionTracker(bookId: book.id, api: api); s.start(); session = s
            LiveActivityManager.shared.start(book: book, percent: book.progress.percent, detail: "Page \(start + 1) of \(r.count)", minutesToday: app.stats?.today.minutes ?? 0, goal: app.stats?.today.goal ?? 20)
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        guard spreads.indices.contains(index), let api = app.api else { return }
        let last = spreads[index].last ?? 0, first = spreads[index].first ?? 0
        let pct = pages.count > 1 ? Double(last) / Double(pages.count - 1) : 1
        session?.page(); session?.progress(pct)
        LiveActivityManager.shared.update(percent: pct, detail: "Page \(last + 1) of \(pages.count)")
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700)); guard !Task.isCancelled else { return }
            await sendProgress(api: api, first: first, last: last, pct: pct)
        }
    }
    private func flushProgress() {
        guard saveTask != nil else { return }
        saveTask?.cancel(); saveTask = nil
        guard spreads.indices.contains(index), let api = app.api else { return }
        let last = spreads[index].last ?? 0, first = spreads[index].first ?? 0
        let pct = pages.count > 1 ? Double(last) / Double(pages.count - 1) : 1
        Task { await sendProgress(api: api, first: first, last: last, pct: pct) }
    }
    private func sendProgress(api: APIClient, first: Int, last: Int, pct: Double) async {
        struct P: Encodable { let locator: String; let percent: Double; let chapterIndex: Int; let chapterTitle: String; let chapterFraction: Double }
        _ = try? await api.send("/api/books/\(book.id)/progress", method: "PUT", body: P(locator: "\(first)", percent: pct, chapterIndex: last, chapterTitle: "Page \(last + 1)", chapterFraction: 1), as: OK.self)
    }
}

private struct ComicImage: View {
    @Environment(AppModel.self) private var app
    let page: ComicPage; let fit: String
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                let img = Image(uiImage: image).resizable()
                switch fit {
                case "width": img.aspectRatio(contentMode: .fit).frame(maxWidth: .infinity)
                case "height": img.aspectRatio(contentMode: .fit).frame(maxHeight: .infinity)
                default: img.aspectRatio(contentMode: .fit)
                }
            } else { Color.black.overlay { ShelfLoader(size: 22) } }
        }
        .task(id: page.url) { if let api = app.api { image = await ImageCache.shared.image(page.url, api: api) } }
        .accessibilityLabel("Page \(page.index + 1)")
    }
}
