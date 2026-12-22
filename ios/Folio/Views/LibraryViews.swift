import SwiftUI

struct FeedRoute: Hashable { let sourceId: Int; let url: String?; let title: String }

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: Int?
    @State private var query = ""

    var body: some View {
        let sid = selected ?? model.sources.first?.id
        Group {
            if model.sources.isEmpty {
                ContentUnavailableView("No libraries yet", systemImage: "books.vertical", description: Text("Add an OPDS library in Settings."))
            } else if let sid {
                VStack(spacing: 0) {
                    if model.sources.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.sources) { s in
                                    Button { selected = s.id } label: {
                                        Text(s.name).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                                            .background(s.id == sid ? Theme.accent.opacity(0.18) : Theme.card, in: Capsule())
                                            .foregroundStyle(s.id == sid ? Theme.accent : .secondary)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 20).padding(.vertical, 8)
                        }
                    }
                    FeedView(route: FeedRoute(sourceId: sid, url: nil, title: model.sources.first { $0.id == sid }?.name ?? "Library")).id(sid)
                }
            }
        }
        .navigationTitle(model.sources.first { $0.id == sid }?.name ?? "Library")
        .searchable(text: $query, prompt: "Search all libraries")
        .onSubmit(of: .search) { }
        .overlay { if !query.isEmpty { SearchResultsView(query: query).background(Theme.background) } }
        .navigationDestination(for: FeedRoute.self) { FeedView(route: $0) }
        .background(Theme.background)
    }
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    let route: FeedRoute
    @State private var feed: Feed?
    @State private var error: String?
    @State private var loadingMore = false
    @State private var detail: Entry?
    @AppStorage(LibraryView_.key) private var mode = "grid"

    private let grid = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            if let error { Text(error).foregroundStyle(.red).padding() }
            if let feed {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(feed.groups ?? [], id: \.title) { g in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(g.title).font(Theme.display(21))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) { ForEach(g.entries.filter(\.isBook)) { e in Button { detail = e } label: { BookTile(entry: e).frame(width: 112) }.buttonStyle(.plain) } }
                            }.scrollClipDisabled()
                        }
                    }
                    let navs = feed.entries.filter { !$0.isBook }
                    if !navs.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                            ForEach(navs) { e in
                                NavigationLink(value: FeedRoute(sourceId: route.sourceId, url: e.href, title: e.title)) { NavTile(entry: e) }.buttonStyle(.plain)
                            }
                        }
                    }
                    let books = feed.entries.filter(\.isBook)
                    if !books.isEmpty && mode == "shelf" {
                        BookshelfView(entries: books) { detail = $0 }
                        if feed.links.nextURL != nil { Button("Load more") { Task { await loadMore() } }.frame(maxWidth: .infinity) }
                    } else if !books.isEmpty {
                        LazyVGrid(columns: grid, alignment: .leading, spacing: 24) {
                            ForEach(books) { e in
                                Button { detail = e } label: { BookTile(entry: e) }.buttonStyle(.plain)
                                    .onAppear { if e.id == books.last?.id { Task { await loadMore() } } }
                            }
                        }
                    }
                    if feed.entries.isEmpty && (feed.groups ?? []).isEmpty { ContentUnavailableView("This shelf is empty", systemImage: "tray") }
                    if loadingMore { ProgressView().frame(maxWidth: .infinity) }
                }.padding(20)
            } else if error == nil {
                ShelfLoader().padding(60)
            }
        }
        .background(Theme.background)
        .navigationTitle(route.url == nil ? "" : route.title)
        .navigationBarTitleDisplayMode(route.url == nil ? .automatic : .inline)
        .refreshable { await load(refresh: true) }
        .toolbar { if feed?.entries.contains(where: \.isBook) == true { ToolbarItem(placement: .topBarTrailing) { ViewModePicker() } } }
        .task { if feed == nil { await load() } }
        .sheet(item: $detail) { BookDetailSheet(entry: $0) }
    }

    private func path(_ url: String?, refresh: Bool = false) -> String {
        var p = "/api/sources/\(route.sourceId)/feed?"
        if let url { p += "url=\(url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")&" }
        if refresh { p += "refresh=1" }
        return p
    }
    func load(refresh: Bool = false) async {
        guard let api = model.api else { return }
        do { feed = try await api.send(path(route.url, refresh: refresh)); error = nil } catch { self.error = error.localizedDescription }
    }
    func loadMore() async {
        guard let api = model.api, let next = feed?.links.nextURL, !loadingMore else { return }
        loadingMore = true; defer { loadingMore = false }
        if let more: Feed = try? await api.send(path(next)) { feed?.entries += more.entries; feed?.links = more.links }
    }
}

struct NavTile: View {
    let entry: Entry
    var icon: String {
        let t = entry.title.lowercased()
        if t.contains("author") { return "person.2" }
        if t.contains("series") { return "square.stack.3d.up" }
        if t.contains("new") || t.contains("recent") || t.contains("latest") { return "clock" }
        if ["tag", "genre", "categor", "subject", "shel", "collection", "librar"].contains(where: t.contains) { return "tag" }
        if ["rated", "popular", "best", "hot"].contains(where: t.contains) { return "star" }
        if ["reading", "deck", "progress"].contains(where: t.contains) { return "bookmark" }
        return "folder"
    }
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let p = entry.imagePath { CoverView(path: p, title: entry.title).frame(width: 30).shadow(radius: 0) }
                else { Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.accent) }
            }.frame(width: 38, height: 38).background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.body.weight(.semibold)).lineLimit(1)
                if let s = entry.summary, !s.isEmpty { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }.card(padding: 12, radius: 14)
    }
}

struct RecentGridView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [Entry] = []
    @State private var filter: Int?
    @State private var detail: Entry?
    @AppStorage(LibraryView_.key) private var mode = "grid"
    var body: some View {
        ScrollView {
            if model.sources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { chip("All", nil); ForEach(model.sources) { chip($0.name, $0.id) } }.padding(.horizontal, 20)
                }
            }
            let shown = items.filter { filter == nil || $0.sourceId == filter }
            if mode == "shelf" { BookshelfView(entries: shown) { detail = $0 }.padding(.vertical, 20) }
            else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 16, alignment: .top)], spacing: 24) {
                    ForEach(shown) { e in
                        Button { detail = e } label: { BookTile(entry: e, showNew: true) }.buttonStyle(.plain).disabled(!e.isBook)
                    }
                }.padding(20)
            }
        }
        .background(Theme.background)
        .navigationTitle("Recently added")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ViewModePicker() } }
        .task { if let api = model.api, let r: RecentResponse = try? await api.send("/api/recent?limit=100") { items = r.items } }
        .sheet(item: $detail) { BookDetailSheet(entry: $0) }
    }
    func chip(_ t: String, _ id: Int?) -> some View {
        Button { filter = id } label: { Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(filter == id ? Theme.accent.opacity(0.18) : Theme.card, in: Capsule()).foregroundStyle(filter == id ? Theme.accent : .secondary) }.buttonStyle(.plain)
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var results: [SearchResult]?
    @State private var detail: Entry?
    var body: some View {
        ScrollView {
            if let results {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(results) { r in
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: r.source.name, subtitle: r.error ?? "\(r.entries.count) result\(r.entries.count == 1 ? "" : "s")")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 16, alignment: .top)], spacing: 22) {
                                ForEach(r.entries.filter(\.isBook)) { e in Button { detail = e } label: { BookTile(entry: e) }.buttonStyle(.plain) }
                            }
                        }
                    }
                }.padding(20)
            } else { ShelfLoader().padding(60) }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let api = model.api else { return }
            results = nil
            let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            results = (try? await api.send("/api/search?q=\(q)", as: SearchResponse.self))?.results ?? []
        }
        .sheet(item: $detail) { BookDetailSheet(entry: $0) }
    }
}

struct BookDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                CoverView(path: entry.coverUrl?.isEmpty == false ? entry.coverUrl : entry.imagePath, title: entry.title, author: entry.authorLine, percent: entry.percent, finished: entry.finished ?? false).frame(width: 170).padding(.top, 30)
                VStack(spacing: 6) {
                    if let s = entry.sourceName { Text(s.uppercased()).font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(.secondary) }
                    Text(entry.title).font(Theme.display(26)).multilineTextAlignment(.center)
                    Text(entry.authorLine).foregroundStyle(.secondary)
                    if let s = entry.series, !s.isEmpty { Text("\(s)\(entry.seriesIndex.map { $0.isEmpty ? "" : " · Book \($0)" } ?? "")").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent) }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
                if model.isLocal && entry.format == "cbr" {
                    Label("CBR comics require a Folio server. Convert to CBZ or connect a server.", systemImage: "server.rack")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                } else if entry.readable {
                    Button {
                        busy = true; error = nil
                        Task {
                            do {
                                if let book = try await model.prepare(entry: entry) {
                                    dismiss()
                                    try? await Task.sleep(for: .milliseconds(350))
                                    model.openBook = .init(book: book)
                                }
                            } catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    } label: {
                        HStack { if busy { ProgressView().tint(.black) }; Label(entry.format == "audio" ? "Listen" : (entry.percent ?? 0) > 0 ? "Continue reading" : "Read now", systemImage: entry.format == "audio" ? "headphones" : "book").bold() }
                            .frame(maxWidth: 280).padding(.vertical, 14)
                    }.background(Theme.accent, in: Capsule()).foregroundStyle(.black).disabled(busy)
                    if let bid = entry.bookId, let fmt = entry.format, !fmt.isEmpty,
                       FileManager.default.fileExists(atPath: APIClient.localFile(id: bid, format: fmt).path) {
                        Label("Downloaded for offline reading", systemImage: "arrow.down.circle.fill")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("This format isn't supported yet.").foregroundStyle(.secondary)
                }
                let formats = Array(Set((entry.acquisitions ?? []).compactMap(\.format).filter { !$0.isEmpty })).sorted()
                let tags = formats + (entry.categories ?? []).prefix(3).filter { !formats.contains($0) }
                if !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(tags, id: \.self) { Text($0.count <= 5 ? $0.uppercased() : $0).font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.card, in: Capsule()) } }
                    }
                }
                if let s = entry.summary, !s.isEmpty { Text(s).foregroundStyle(.secondary).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading) }
            }.padding(24)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .background(Theme.background)
    }
}
