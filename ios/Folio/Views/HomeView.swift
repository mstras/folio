import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var detail: Entry?
    @State private var addingLibrary = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        return h < 5 ? "Late night reading" : h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if let e = model.error { errorBanner(e) }
                if !model.isConnected || (model.sources.isEmpty && !model.loading) {
                    emptyState
                } else {
                    hero
                    recentShelf
                    librariesSection
                    keepReading
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Theme.background)
        .refreshable { await model.refresh(force: true) }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $detail) { BookDetailSheet(entry: $0) }
        .sheet(isPresented: $addingLibrary) { SourceEditor(draft: SourceDraft()) }
        .navigationDestination(for: FeedRoute.self) { FeedView(route: $0) }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).padding(.top, 2)
            Text(message).font(.footnote).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") { Task { await model.refresh(force: true) } }.font(.footnote.weight(.semibold))
            Button { model.error = nil } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                .accessibilityLabel("Dismiss error")
        }
        .card(padding: 12, radius: 14)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting).font(Theme.display(32))
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let s = model.stats { StreakPill(stats: s) }
        }
    }

    @ViewBuilder private var hero: some View {
        if let b = model.reading.first {
            HeroCard(book: b, pace: model.stats?.percentPerHour)
        } else if model.loading {
            RoundedRectangle(cornerRadius: 28).fill(Theme.card).frame(height: 240).redacted(reason: .placeholder)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("START SOMETHING NEW").font(.caption.weight(.semibold)).kerning(1.2).foregroundStyle(.secondary)
                Text("Nothing on the go yet.").font(Theme.display(26))
                Text("Pick something from your recently added books below.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).card(padding: 24, radius: 28)
        }
    }

    private var recentShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Recently added", subtitle: "Newest arrivals across \(model.sources.count > 1 ? "your \(model.sources.count) libraries" : "your library")") {
                NavigationLink("See all") { RecentGridView() }.font(.subheadline.weight(.semibold))
            }
            if model.recent.isEmpty && model.loading {
                ScrollView(.horizontal) { HStack(spacing: 16) { ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Theme.card).frame(width: 128, height: 192) } } }
            } else if model.recent.isEmpty {
                Text(model.recentErrors.first?.error ?? "No recently added feed found.").foregroundStyle(.secondary).frame(maxWidth: .infinity).card()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(model.recent) { e in
                            if e.isBook {
                                Button { detail = e } label: { BookTile(entry: e, showNew: true).frame(width: 128) }.buttonStyle(.plain)
                            } else if let sid = e.sourceId, let href = e.href {
                                NavigationLink(value: FeedRoute(sourceId: sid, url: href, title: e.title)) { BookTile(entry: e).frame(width: 128) }.buttonStyle(.plain)
                            }
                        }
                    }.padding(.vertical, 6)
                }.scrollClipDisabled()
            }
        }
    }

    private var librariesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Your libraries", subtitle: "Authors, series and shelves, one tap away")
            ForEach(model.sources) { s in LibraryCard(source: s, covers: model.recent.filter { $0.sourceId == s.id && $0.imagePath != nil }) }
        }
    }

    @ViewBuilder private var keepReading: some View {
        let others = Array(model.reading.dropFirst())
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Keep reading", subtitle: "Pick up where you left off")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(others) { b in
                            Button { model.openBook = .init(book: b) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CoverView(path: b.coverUrl, title: b.title, author: b.authors, percent: b.progress.percent, format: b.format)
                                    Text(b.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text("\(Int(b.progress.percent * 100))% · \(b.authors)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }.frame(width: 120)
                            }.buttonStyle(.plain)
                            .contextMenu { BookActions(book: b) {} }
                        }
                    }.padding(.vertical, 6)
                }.scrollClipDisabled()
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            FolioMark().frame(width: 52, height: 52).padding(.bottom, 4)
            Text("WELCOME TO FOLIO").font(.caption.weight(.semibold)).kerning(1.2).foregroundStyle(.secondary)
            Text("Connect your first library").font(Theme.display(26))
            Text("Add your Calibre-Web, Komga, Kavita, Audiobookshelf, or OPDS library and your newest books will show up here.").foregroundStyle(.secondary)
            Button { addingLibrary = true } label: {
                Label("Add library", systemImage: "plus").font(.subheadline.bold()).padding(.horizontal, 18).padding(.vertical, 11)
            }
            .background(Theme.accent, in: Capsule()).foregroundStyle(.black).padding(.top, 4)
        }.frame(maxWidth: .infinity, alignment: .leading).card(padding: 24, radius: 28)
    }
}

struct StreakPill: View {
    let stats: Stats
    var body: some View {
        let p = min(1, Double(stats.today.minutes) / Double(max(1, stats.today.goal)))
        HStack(spacing: 8) {
            ZStack { Circle().stroke(.secondary.opacity(0.3), lineWidth: 3); Circle().trim(from: 0, to: p).stroke(Theme.accent, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }.frame(width: 16, height: 16)
            Text("\(stats.today.minutes)/\(stats.today.goal)m").font(.footnote.weight(.semibold))
            Divider().frame(height: 14)
            Image(systemName: "flame.fill").font(.footnote).foregroundStyle(stats.streak.current > 0 ? Theme.accent : .secondary)
            Text("\(stats.streak.current)").font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.card, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line))
    }
}

struct HeroCard: View {
    @Environment(AppModel.self) private var model
    let book: Book
    let pace: Double?
    @State private var bg: UIImage?

    var body: some View {
        let pct = book.progress.percent
        let left: Int? = pace.flatMap { $0 > 0 && book.format != "audio" ? Int(((1 - pct) * 100 / $0) * 60) : nil }
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 18) {
                CoverView(path: book.coverUrl, title: book.title, author: book.authors).frame(width: 112)
                    .rotation3DEffect(.degrees(8), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.format == "audio" ? "CONTINUE LISTENING" : "CONTINUE READING").font(.caption2.weight(.semibold)).kerning(1.2).foregroundStyle(.secondary)
                    Text(book.title).font(Theme.display(24)).lineLimit(3)
                    Text(book.authors).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text("**\(Int(pct * 100))%** complete")
                    if !book.progress.chapterTitle.isEmpty { Text(book.progress.chapterTitle).lineLimit(1) }
                    if let left, left > 0, left < 6000 { Text("**~\(formatMinutes(left))** left") }
                }.font(.footnote).foregroundStyle(.primary.opacity(0.75))
                ProgressView(value: pct).tint(Theme.accent)
            }
            HStack(spacing: 10) {
                Button { model.openBook = .init(book: book) } label: {
                    Label("Resume", systemImage: book.format == "audio" ? "headphones" : "play.fill").font(.subheadline.bold()).padding(.horizontal, 18).padding(.vertical, 11)
                }.background(Theme.accent, in: Capsule()).foregroundStyle(.black)
                if book.recapOffer {
                    Button { model.openBook = .init(book: book, forceRecap: true) } label: {
                        Label("Story so far", systemImage: "sparkles").font(.subheadline.bold()).padding(.horizontal, 16).padding(.vertical, 11)
                    }.background(.ultraThinMaterial, in: Capsule()).foregroundStyle(.primary)
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Theme.card
                if let bg { Image(uiImage: bg).resizable().aspectRatio(contentMode: .fill).blur(radius: 50).opacity(0.55).saturation(1.5) }
                LinearGradient(colors: [Theme.card.opacity(0.3), Theme.card.opacity(0.9)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Theme.line))
        .task(id: book.coverUrl) {
            guard let api = model.api, !book.coverUrl.isEmpty else { bg = nil; return }
            bg = await ImageCache.shared.image(book.coverUrl, api: api)
        }
    }
}

struct LibraryCard: View {
    let source: Source
    let covers: [Entry]
    var body: some View {
        NavigationLink(value: FeedRoute(sourceId: source.id, url: nil, title: source.name)) {
            HStack(alignment: .center, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    ForEach(Array(covers.prefix(3).enumerated()), id: \.offset) { i, e in
                        CoverView(path: e.imagePath, title: e.title).frame(width: 56)
                            .rotationEffect(.degrees([-9.0, -1, 7][i])).offset(x: CGFloat(i) * 22, y: i == 1 ? -5 : 0)
                    }
                    if covers.isEmpty { Image(systemName: "books.vertical.fill").font(.system(size: 40)).foregroundStyle(Theme.accent).frame(width: 100, height: 90) }
                }.frame(width: 104, height: 96, alignment: .bottomLeading)
                VStack(alignment: .leading, spacing: 6) {
                    Text(source.name).font(Theme.display(20)).foregroundStyle(.primary)
                    Text(source.typeLabel.uppercased()).font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(.secondary)
                    if let e = source.error { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
                    else {
                        FlowChips(shortcuts: Array((source.shortcuts ?? []).prefix(4)), sourceId: source.id)
                    }
                }
                Spacer(minLength: 0)
            }
            .card(padding: 16)
        }.buttonStyle(.plain)
    }
}

struct FlowChips: View {
    let shortcuts: [Shortcut]; let sourceId: Int
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips(shortcuts) }
            HStack(spacing: 6) { chips(Array(shortcuts.prefix(3))) }
            HStack(spacing: 6) { chips(Array(shortcuts.prefix(2))) }
        }
    }
    @ViewBuilder func chips(_ list: [Shortcut]) -> some View {
        ForEach(list, id: \.href) { s in
            NavigationLink(value: FeedRoute(sourceId: sourceId, url: s.href, title: s.title)) {
                Text(s.title.replacingOccurrences(of: " Books", with: "")).font(.caption.weight(.medium)).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.background, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line)).foregroundStyle(.secondary)
            }.buttonStyle(.plain)
        }
    }
}
