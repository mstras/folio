import SwiftUI
import PDFKit

struct PDFReaderView: View {
    @Environment(\.colorScheme) private var systemScheme
    let book: Book; let forceRecap: Bool
    var body: some View { DownloadGate(book: book) { file in PDFReaderContent(book: book, file: file, forceRecap: forceRecap, systemScheme: systemScheme) } }
}

private struct OutlineItem: Identifiable { let id = UUID(); let label: String; let page: Int?; let depth: Int }

private final class PDFHolder: ObservableObject {
    let view = PDFView()
    var doc: PDFDocument?
}

private struct PDFKitView: UIViewRepresentable {
    let holder: PDFHolder; let bg: UIColor; let onTap: () -> Void
    func makeUIView(context: Context) -> PDFView {
        let v = holder.view
        v.document = holder.doc
        v.displayMode = .singlePage; v.displayDirection = .horizontal; v.autoScales = true
        v.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 20])
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)); tap.cancelsTouchesInView = false
        v.addGestureRecognizer(tap)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) { v.backgroundColor = bg; context.coordinator.onTap = onTap }
    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }
    final class Coordinator: NSObject { var onTap: () -> Void; init(onTap: @escaping () -> Void) { self.onTap = onTap }; @objc func tapped() { onTap() } }
}

private struct PDFReaderContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let book: Book; let file: URL; let forceRecap: Bool; let systemScheme: ColorScheme
    @StateObject private var holder = PDFHolder()
    @StateObject private var speech = Speech()
    @State private var prefs = ReaderPrefs.load()
    @State private var page = 1
    @State private var count = 1
    @State private var loadError: String?
    @State private var chrome = false
    @State private var outline: [OutlineItem] = []
    @State private var showTOC = false
    @State private var showAppearance = false
    @State private var showGrid = false
    @State private var showRecap = false
    @State private var recapPrompt = false
    @State private var speaking = false
    @State private var session: SessionTracker?
    @State private var saveTask: Task<Void, Never>?
    @AppStorage("pdfInvert") private var invert = true

    private var theme: ReaderTheme { .named(prefs.resolvedTheme(systemScheme)) }
    private var chapter: String? { outline.last { ($0.page ?? .max) <= page }?.label }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            if let loadError {
                VStack(spacing: 14) {
                    Text(loadError).foregroundStyle(.red).multilineTextAlignment(.center)
                    Button("Close") { dismiss() }
                }.padding(32)
            } else {
                if prefs.texture { PaperTexture() }
                Group {
                    if theme.dark && invert { PDFKitView(holder: holder, bg: .white, onTap: { chrome.toggle() }).colorInvert().hueRotation(.degrees(180)) }
                    else { PDFKitView(holder: holder, bg: UIColor(theme.bg), onTap: { chrome.toggle() }) }
                }.ignoresSafeArea(edges: .bottom)
                if !chrome { VStack { Spacer(); Text("\(page) of \(count)").font(.caption2).foregroundStyle(theme.muted).padding(.bottom, 6) } }
                if chrome {
                    VStack(spacing: 0) {
                        HStack(spacing: 4) {
                            btn("chevron.left", label: "Close") { dismiss() }
                            btn("list.bullet", label: "Contents") { showTOC = true }
                            btn("square.grid.3x3", label: "All pages") { showGrid = true }
                            Spacer()
                            VStack(spacing: 0) { Text(book.title).font(Theme.display(15)).lineLimit(1); Text(chapter ?? book.authors).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer()
                            btn("sparkles", label: "Story so far") { showRecap = true }
                            btn(speaking ? "speaker.wave.2.fill" : "speaker.wave.2", label: speaking ? "Stop reading aloud" : "Read aloud") { if speaking { stopSpeech() } else { speaking = true; speakPage() } }
                            btn("textformat.size", label: "Appearance") { showAppearance = true }
                        }.padding(.horizontal, 8).padding(.vertical, 6).background(.bar)
                        Spacer()
                        HStack {
                            Text("Page \(page)").font(.caption).frame(width: 70, alignment: .leading)
                            Slider(value: Binding(get: { Double(page) }, set: { go(Int($0)) }), in: 1...Double(max(count, 2)), step: 1)
                                .disabled(count <= 1)
                            Text("\(count > 1 ? Int(Double(page - 1) / Double(count - 1) * 100) : 100)%").font(.caption.monospacedDigit()).frame(width: 40)
                        }.padding(16).background(.bar)
                    }.foregroundStyle(theme.fg).transition(.opacity)
                }
                if speaking { VStack { Spacer(); SpeechBar(speech: speech, prefs: $prefs, onToggle: { speech.playing ? speech.pause() : speakPage() }, onClose: stopSpeech).padding(.bottom, chrome ? 90 : 24) } }
                if recapPrompt { VStack { Spacer(); RecapPrompt(book: book, onYes: { recapPrompt = false; showRecap = true }, onNo: { recapPrompt = false }).padding(.bottom, 40) } }
            }
        }
        .preferredColorScheme(theme.dark ? .dark : .light)
        .statusBarHidden(!chrome && loadError == nil)
        .animation(.easeInOut(duration: 0.2), value: chrome)
        .sheet(isPresented: $showRecap) { RecapSheet(book: book, api: app.api, chapterIndex: page - 1, chapterFraction: 1) }
        .sheet(isPresented: $showAppearance) {
            AppearanceSheet(prefs: $prefs, pdf: true, pdfInvert: $invert).presentationDetents([.medium])
        }
        .sheet(isPresented: $showTOC) {
            NavigationStack {
                List(outline) { o in Button { if let p = o.page { go(p) }; showTOC = false } label: { HStack { Text(o.label).padding(.leading, CGFloat(o.depth) * 16); Spacer(); if let p = o.page { Text("\(p)").foregroundStyle(.secondary) } } } }
                    .overlay { if outline.isEmpty { ContentUnavailableView("No outline", systemImage: "list.bullet") } }
                    .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(isPresented: $showGrid) {
            PDFGridSheet(file: file, count: count, currentPage: page) { n in go(n); showGrid = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: holder.view)) { _ in pageChanged() }
        .onChange(of: prefs.orientationLock) { _, v in OrientationLock.set(v) }
        .onChange(of: prefs) { _, p in p.save(); speech.rate = p.rate; speech.voice = p.voice; UIApplication.shared.isIdleTimerDisabled = p.keepAwake }
        .onAppear(perform: setup)
        .onDisappear { flushProgress(); session?.stop(); speech.pause(); UIApplication.shared.isIdleTimerDisabled = false; OrientationLock.set("auto"); LiveActivityManager.shared.end() }
    }

    private func btn(_ n: String, label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: n).font(.system(size: 18)).frame(width: 40, height: 40) }.accessibilityLabel(label)
    }

    private func setup() {
        guard holder.doc == nil else { return }
        guard let doc = PDFDocument(url: file), doc.pageCount > 0 else {
            loadError = "This PDF could not be opened."
            return
        }
        holder.doc = doc; holder.view.document = doc
        count = doc.pageCount
        let start = min(max(1, Int(book.progress.locator) ?? 1), doc.pageCount)
        if let p = doc.page(at: start - 1) { holder.view.go(to: p) }
        page = start
        var items: [OutlineItem] = []
        func walk(_ o: PDFOutline?, _ depth: Int) { guard let o else { return }; for i in 0..<o.numberOfChildren { if let c = o.child(at: i) { items.append(.init(label: c.label ?? "", page: c.destination?.page.map { doc.index(for: $0) + 1 }, depth: depth)); walk(c, depth + 1) } } }
        walk(doc.outlineRoot, 0); outline = items
        let s = SessionTracker(bookId: book.id, api: app.api); s.start(); session = s
        speech.rate = prefs.rate; speech.voice = prefs.voice
        speech.onSentence = { _ in session?.activity() }
        speech.onFinished = { if page < count { go(page + 1); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { speakPage() } } else { stopSpeech() } }
        OrientationLock.set(prefs.orientationLock)
        UIApplication.shared.isIdleTimerDisabled = prefs.keepAwake
        LiveActivityManager.shared.start(book: book, percent: book.progress.percent, detail: "Page \(start) of \(doc.pageCount)", minutesToday: app.stats?.today.minutes ?? 0, goal: app.stats?.today.goal ?? 20)
        if forceRecap { showRecap = true } else if book.recapOffer { if book.recapMode == "auto" { showRecap = true } else { recapPrompt = true } }
    }

    private func go(_ p: Int) { if let pg = holder.doc?.page(at: min(max(1, p), count) - 1) { holder.view.go(to: pg) } }

    private func pageChanged() {
        guard let doc = holder.doc, let cur = holder.view.currentPage else { return }
        let p = doc.index(for: cur) + 1
        if p != page { session?.page() }
        page = p
        let percent = count > 1 ? Double(p - 1) / Double(count - 1) : 1
        session?.progress(percent)
        LiveActivityManager.shared.update(percent: percent, detail: chapter ?? "Page \(p) of \(count)")
        saveTask?.cancel()
        saveTask = Task { [api = app.api, chapter] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let api else { return }
            await sendProgress(api: api, p: p, percent: percent, chapter: chapter)
        }
    }

    private func flushProgress() {
        guard saveTask != nil else { return }
        saveTask?.cancel(); saveTask = nil
        guard let api = app.api, holder.doc != nil else { return }
        let p = page
        let percent = count > 1 ? Double(p - 1) / Double(count - 1) : 1
        let ch = chapter
        Task { await sendProgress(api: api, p: p, percent: percent, chapter: ch) }
    }

    private func sendProgress(api: APIClient, p: Int, percent: Double, chapter: String?) async {
        struct P: Encodable { let locator: String; let percent: Double; let chapterIndex: Int; let chapterTitle: String; let chapterFraction: Double }
        _ = try? await api.send("/api/books/\(book.id)/progress", method: "PUT", body: P(locator: "\(p)", percent: percent, chapterIndex: p - 1, chapterTitle: chapter ?? "Page \(p)", chapterFraction: 1), as: OK.self)
    }

    private func speakPage() {
        let text = (holder.doc?.page(at: page - 1)?.string ?? "").replacingOccurrences(of: "\n", with: " ")
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, _, _, _ in if let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty { sentences.append(s) } }
        if sentences.isEmpty { speech.onFinished?(); return }
        speech.load(sentences); speech.play(); session?.playing = true
    }
    private func stopSpeech() { speech.pause(); speaking = false; session?.playing = false }
}

private actor PDFThumbRenderer {
    private let url: URL
    private var doc: PDFDocument?
    init(url: URL) { self.url = url }
    func render(index: Int) -> UIImage? {
        if doc == nil { doc = PDFDocument(url: url) }
        return doc?.page(at: index)?.thumbnail(of: CGSize(width: 200, height: 280), for: .cropBox)
    }
}

private struct PDFGridSheet: View {
    let count: Int; let currentPage: Int; let onPick: (Int) -> Void
    @State private var renderer: PDFThumbRenderer
    init(file: URL, count: Int, currentPage: Int, onPick: @escaping (Int) -> Void) {
        self.count = count; self.currentPage = currentPage; self.onPick = onPick
        _renderer = State(initialValue: PDFThumbRenderer(url: file))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                    ForEach(1...max(count, 1), id: \.self) { n in
                        Button { onPick(n) } label: {
                            VStack(spacing: 4) {
                                PDFThumb(renderer: renderer, index: n - 1).frame(height: 140).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(n == currentPage ? Theme.accent : .clear, lineWidth: 2))
                                Text("\(n)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }.navigationTitle("All pages").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PDFThumb: View {
    let renderer: PDFThumbRenderer; let index: Int
    @State private var img: UIImage?
    var body: some View {
        Group { if let img { Image(uiImage: img).resizable().aspectRatio(contentMode: .fit) } else { Color.secondary.opacity(0.15) } }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: index) {
                guard img == nil else { return }
                img = await renderer.render(index: index)
            }
    }
}
