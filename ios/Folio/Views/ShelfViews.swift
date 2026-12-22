import SwiftUI

/// Library view preference: covers grid or bookshelf.
enum LibraryView_ { static let key = "libraryView" }

struct ViewModePicker: View {
    @AppStorage(LibraryView_.key) private var mode = "grid"
    var body: some View {
        Picker("View", selection: $mode) { Label("Covers", systemImage: "square.grid.2x2").tag("grid"); Label("Shelf", systemImage: "books.vertical").tag("shelf") }
            .pickerStyle(.segmented).frame(width: 150)
    }
}

/// Books as spines on shelves; new arrivals lean in like the Folio mark.
struct BookshelfView: View {
    let entries: [Entry]
    var leanNew = true
    let onOpen: (Entry) -> Void
    @State private var width: CGFloat = 360
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(Array(pack(width: width - 24).enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(row, id: \.id) { e in SpineView(entry: e, leaning: leanNew && e.isNew).onTapGesture { onOpen(e) } }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 12)
                    LinearGradient(colors: [Brand.deep, Brand.deep.opacity(0.7)], startPoint: .top, endPoint: .bottom).frame(height: 12).clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
    }
    // Greedy line-packing so each shelf is filled before starting the next.
    private func pack(width: CGFloat) -> [[Entry]] {
        var rows: [[Entry]] = [[]]; var x: CGFloat = 0
        for e in entries where e.isBook {
            let w = SpineView.width(e) + 4 + (e.isNew && leanNew ? 26 : 0)
            if x + w > width, !rows[rows.count - 1].isEmpty { rows.append([]); x = 0 }
            rows[rows.count - 1].append(e); x += w
        }
        return rows.filter { !$0.isEmpty }
    }
}

struct SpineView: View {
    @Environment(AppModel.self) private var app
    let entry: Entry; var leaning = false
    @State private var color: Color?
    static func hash(_ s: String) -> Int { s.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff } }
    static func width(_ e: Entry) -> CGFloat { max(34, min(58, 26 + CGFloat(e.title.count) * 1.1)) }
    private static let palette: [Color] = [Color(hex: 0x2b4c5e), Color(hex: 0x6b2d2d), Color(hex: 0x3d5a3c), Color(hex: 0x5a4a2b), Color(hex: 0x40345e), Color(hex: 0x2e5a57)]
    var body: some View {
        let h = Self.hash(entry.title)
        let height = CGFloat(196 + (h % 5) * 11)
        ZStack {
            (color ?? Self.palette[h % Self.palette.count])
            LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .white.opacity(0.14), location: 0.18), .init(color: .clear, location: 0.4), .init(color: .black.opacity(0.32), location: 1)], startPoint: .leading, endPoint: .trailing)
            VStack {
                Capsule().fill(.white.opacity(0.5)).frame(height: 3).padding(.horizontal, 6)
                Spacer()
                Text(entry.title).font(.system(size: 13, weight: .semibold, design: .serif)).lineLimit(1).fixedSize()
                    .rotationEffect(.degrees(90)).frame(width: 20, height: height * 0.62)
                Spacer()
                Text((entry.authors?.first ?? "").uppercased()).font(.system(size: 8.5, weight: .medium)).kerning(0.6).lineLimit(1).fixedSize()
                    .rotationEffect(.degrees(90)).frame(width: 14, height: height * 0.22).opacity(0.85)
            }.padding(.vertical, 8).foregroundStyle(Color(hex: 0xfff8ec))
            if let p = entry.percent, p > 0, entry.finished != true {
                VStack { Spacer(); HStack { Brand.main.frame(width: Self.width(entry) * p, height: 3); Spacer(minLength: 0) } }
            }
        }
        .frame(width: Self.width(entry), height: height)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 4))
        .rotationEffect(.degrees(leaning ? 8 : 0), anchor: .bottomLeading)
        .padding(.trailing, leaning ? 26 : 0)
        .accessibilityElement().accessibilityLabel("\(entry.title), \(entry.authorLine)").accessibilityAddTraits(.isButton)
        .task(id: entry.imagePath) {
            guard color == nil, let p = entry.imagePath, let api = app.api, let img = await ImageCache.shared.image(p, api: api), let avg = img.averageColor else { return }
            color = Color(uiColor: avg)
        }
    }
}

extension UIImage {
    /// Average colour, darkened a touch so spine text stays legible.
    var averageColor: UIColor? {
        guard let cg = cgImage else { return nil }
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let d = ctx?.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let k: CGFloat = 0.82
        return UIColor(red: CGFloat(d[0]) / 255 * k, green: CGFloat(d[1]) / 255 * k, blue: CGFloat(d[2]) / 255 * k, alpha: 1)
    }
}

/// Books you've opened: reading, finished, archived. Archive hides a book from Home but keeps notes and stats.
struct BooksView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(LibraryView_.key) private var mode = "grid"
    @State private var tab = "reading"
    @State private var books: [Book]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Show", selection: $tab) { Text("Reading").tag("reading"); Text("Finished").tag("finished"); Text("Archived").tag("archived") }.pickerStyle(.segmented)
                if tab == "archived" { Text("Archived books are hidden from Home. Their highlights, notes and stats are kept.").font(.footnote).foregroundStyle(.secondary) }
                if let books {
                    if books.isEmpty { ContentUnavailableView(tab == "archived" ? "Nothing archived" : tab == "finished" ? "No finished books yet" : "Nothing in progress", systemImage: "books.vertical") }
                    else if mode == "shelf" { BookshelfView(entries: books.map(entry), leanNew: false) { e in if let b = books.first(where: { $0.id == e.id }) { model.openBook = .init(book: b) } } }
                    else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 16, alignment: .top)], spacing: 24) {
                            ForEach(books) { b in
                                Button { model.openBook = .init(book: b) } label: { BookTile(entry: entry(b)) }.buttonStyle(.plain)
                                    .contextMenu { BookActions(book: b) { await load() } }
                            }
                        }
                    }
                } else { ShelfLoader().frame(maxWidth: .infinity).padding(60) }
            }.padding(20)
        }
        .background(Theme.background)
        .navigationTitle("My books")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ViewModePicker() } }
        .task(id: tab) { await load() }
        .refreshable { await load() }
    }
    private func load() async { books = (try? await model.api?.send("/api/books?status=\(tab)", as: [Book].self)) ?? [] }
    private func entry(_ b: Book) -> Entry {
        Entry(id: b.id, kind: "book", title: b.title, authors: [b.authors], format: b.format, coverUrl: b.coverUrl, thumbUrl: b.coverUrl, percent: b.progress.percent, finished: b.finishedAt.map { $0 > 0 }, opened: true)
    }
}

/// Archive / finished / offline download actions for a book, used in context menus.
struct BookActions: View {
    @Environment(AppModel.self) private var model
    let book: Book; let done: () async -> Void
    var body: some View {
        if book.archived == true {
            Button { act("archive", ["archived": false]) } label: { Label("Unarchive", systemImage: "tray.and.arrow.up") }
        } else {
            Button { act("archive", ["archived": true]) } label: { Label("Archive", systemImage: "archivebox") }
            Button { act("finished", ["finished": !((book.finishedAt ?? 0) > 0)]) } label: { Label((book.finishedAt ?? 0) > 0 ? "Mark as unread" : "Mark as finished", systemImage: "checkmark.circle") }
        }
        if APIClient.isDownloaded(book) {
            Button(role: .destructive) { removeDownload() } label: { Label("Remove download", systemImage: "trash") }
        }
    }
    private func act(_ path: String, _ body: [String: Bool]) {
        Task {
            _ = try? await model.api?.send("/api/books/\(book.id)/\(path)", method: "POST", body: body, as: Book.self)
            await done(); await model.refresh()
        }
    }
    private func removeDownload() {
        APIClient.removeLocalFile(for: book)
        Task {
            if model.isLocal { _ = try? await model.api?.send("/api/books/\(book.id)/file", method: "DELETE", as: OK.self) }
            await done(); await model.refresh()
        }
    }
}
