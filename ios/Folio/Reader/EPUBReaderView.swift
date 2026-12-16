import SwiftUI
import WebKit

// MARK: - Web plumbing

/// Serves the bundled reader (epub.js, fonts) and the book file under folio://app/ so everything is same-origin.
final class FolioSchemeHandler: NSObject, WKURLSchemeHandler {
    let bookFile: URL
    init(bookFile: URL) { self.bookFile = bookFile }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let name = url.lastPathComponent
        let fileURL: URL? = name == "book.epub" ? bookFile : Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension, subdirectory: "ReaderWeb")
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let mime = ["html": "text/html", "js": "text/javascript", "woff2": "font/woff2", "epub": "application/epub+zip"][url.pathExtension] ?? "application/octet-stream"
        let res = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"])!
        task.didReceive(res); task.didReceive(data); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: EPUBModel?
    init(_ t: EPUBModel) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let body = m.body as? [String: Any] else { return }
        MainActor.assumeIsolated { target?.receive(body) }
    }
}

struct Location: Equatable { var cfi = ""; var index = 0; var frac = 0.0; var percent = 0.0; var chapterTitle = ""; var page = 1; var pages = 1 }
struct TocItem: Identifiable, Hashable { let id = UUID(); let label: String; let href: String; let depth: Int; let index: Int? }
struct Selection: Equatable { let cfi: String; let text: String; let point: CGPoint }

@MainActor final class EPUBModel: ObservableObject {
    let book: Book
    @Published var loc: Location?
    @Published var toc: [TocItem] = []
    @Published var opened = false
    @Published var error: String?
    @Published var selection: Selection?
    @Published var annotations: [Annotation] = []
    @Published var bookmarkCfi: String?
    @Published var hasLocations = false
    var web: WKWebView?
    var api: APIClient?
    var session: SessionTracker?
    let speech = Speech()
    var prefsJSON: () -> String = { "{}" }
    var onOpened: (() -> Void)?
    var onCenterTap: (() -> Void)?
    var onHighlightTap: ((Annotation) -> Void)?
    private var saveTask: Task<Void, Never>?

    init(book: Book) { self.book = book }

    private var locationsFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("loc-\(book.id).json") }

    func makeWebView(file: URL) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(FolioSchemeHandler(bookFile: file), forURLScheme: "folio")
        cfg.userContentController.add(WeakHandler(self), name: "folio")
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false; w.backgroundColor = .clear; w.scrollView.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false; w.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        if #available(iOS 16.4, *) { w.isInspectable = true }
        #endif
        w.load(URLRequest(url: URL(string: "folio://app/reader.html")!))
        web = w
        return w
    }

    func js(_ s: String) { web?.evaluateJavaScript(s, completionHandler: nil) }
    static func quote(_ s: String) -> String { (try? String(data: JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)).map { String($0.dropFirst().dropLast()) } ?? "\"\"" }

    func receive(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "ready":
            let locations = (try? String(contentsOf: locationsFile, encoding: .utf8)).map(Self.quote) ?? "null"
            js("folio.open({url: 'folio://app/book.epub', locator: \(Self.quote(book.progress.locator)), prefs: \(prefsJSON()), locations: \(locations)})")
        case "toc":
            toc = (m["items"] as? [[String: Any]] ?? []).map { TocItem(label: $0["label"] as? String ?? "", href: $0["href"] as? String ?? "", depth: $0["depth"] as? Int ?? 0, index: $0["index"] as? Int) }
        case "opened":
            opened = true; onOpened?(); loadAnnotations()
        case "locations":
            if let d = m["data"] as? String { try? d.write(to: locationsFile, atomically: true, encoding: .utf8) }
            hasLocations = true
        case "relocated":
            let l = Location(cfi: m["cfi"] as? String ?? "", index: m["index"] as? Int ?? 0, frac: m["frac"] as? Double ?? 0, percent: m["percent"] as? Double ?? 0,
                             chapterTitle: m["chapterTitle"] as? String ?? "", page: m["page"] as? Int ?? 1, pages: m["pages"] as? Int ?? 1)
            if loc != nil { session?.page() }
            loc = l; selection = nil
            if FileManager.default.fileExists(atPath: locationsFile.path) { hasLocations = true }
            session?.progress(l.percent)
            saveProgress(l); refreshBookmark()
        case "tap":
            session?.activity(); selection = nil
            if m["zone"] as? String == "center" { onCenterTap?() }
        case "selected":
            selection = Selection(cfi: m["cfi"] as? String ?? "", text: m["text"] as? String ?? "", point: CGPoint(x: m["x"] as? Double ?? 0, y: m["y"] as? Double ?? 0))
        case "highlightTapped":
            if let id = m["id"] as? String, let a = annotations.first(where: { $0.id == id }) { onHighlightTap?(a) }
        case "sentences":
            let items = m["items"] as? [String] ?? []
            if items.isEmpty { js("folio.sectionDone()") } else { speech.load(items); speech.play() }
        case "error":
            if !opened { error = m["message"] as? String ?? "This book could not be opened." }
        default: break
        }
    }

    private func saveProgress(_ l: Location) {
        saveTask?.cancel()
        saveTask = Task { [api, book] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, let api else { return }
            struct P: Encodable { let locator: String; let percent: Double; let chapterIndex: Int; let chapterTitle: String; let chapterFraction: Double }
            _ = try? await api.send("/api/books/\(book.id)/progress", method: "PUT", body: P(locator: l.cfi, percent: l.percent, chapterIndex: l.index, chapterTitle: l.chapterTitle, chapterFraction: l.frac), as: OK.self)
        }
    }

    // Annotations
    static let colors: [String: String] = ["yellow": "#f2c94c", "green": "#6fcf97", "blue": "#56ccf2", "pink": "#f78fb3"]
    func loadAnnotations() {
        Task {
            guard let api else { return }
            annotations = (try? await api.send("/api/books/\(book.id)/annotations", as: [Annotation].self)) ?? []
            for a in annotations where a.kind == "highlight" { draw(a) }
            refreshBookmark()
        }
    }
    private func draw(_ a: Annotation) {
        js("folio.highlight({locator: \(Self.quote(a.locator)), id: \(Self.quote(a.id)), fill: '\(Self.colors[a.color ?? "yellow"] ?? "#f2c94c")'})")
    }
    func highlight(color: String, note: String = "") {
        guard let s = selection, let api else { return }
        selection = nil; js("folio.clearSelection()")
        struct A: Encodable { let kind = "highlight"; let locator: String; let text: String; let color: String; let note: String; let chapterTitle: String }
        Task {
            if let a: Annotation = try? await api.send("/api/books/\(book.id)/annotations", method: "POST", body: A(locator: s.cfi, text: s.text, color: color, note: note, chapterTitle: loc?.chapterTitle ?? "")) {
                annotations.append(a); draw(a)
            }
        }
    }
    func remove(_ a: Annotation) {
        annotations.removeAll { $0.id == a.id }
        if a.kind == "highlight" { js("folio.removeHighlight(\(Self.quote(a.locator)))") }
        refreshBookmark()
        Task { _ = try? await api?.send("/api/annotations/\(a.id)", method: "DELETE", as: OK.self) }
    }
    func toggleBookmark() {
        if let c = bookmarkCfi, let a = annotations.first(where: { $0.kind == "bookmark" && $0.locator == c }) { remove(a); return }
        guard let l = loc, let api else { return }
        struct A: Encodable { let kind = "bookmark"; let locator: String; let text: String; let chapterTitle: String }
        Task {
            if let a: Annotation = try? await api.send("/api/books/\(book.id)/annotations", method: "POST", body: A(locator: l.cfi, text: "\(l.chapterTitle.isEmpty ? "Bookmark" : l.chapterTitle) · \(Int(l.percent * 100))%", chapterTitle: l.chapterTitle)) {
                annotations.append(a); refreshBookmark()
            }
        }
    }
    func refreshBookmark() {
        let cfis = annotations.filter { $0.kind == "bookmark" }.map(\.locator)
        guard !cfis.isEmpty, let data = try? JSONSerialization.data(withJSONObject: cfis), let arr = String(data: data, encoding: .utf8) else { bookmarkCfi = nil; return }
        web?.evaluateJavaScript("folio.isBookmarked(\(arr))") { [weak self] r, _ in MainActor.assumeIsolated { self?.bookmarkCfi = r as? String } }
    }
}

struct EPUBWebView: UIViewRepresentable {
    let model: EPUBModel; let file: URL
    func makeUIView(context: Context) -> WKWebView { model.makeWebView(file: file) }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

// MARK: - Reader view

struct EPUBReaderView: View {
    let book: Book; let forceRecap: Bool
    var body: some View { DownloadGate(book: book) { file in EPUBReaderContent(book: book, file: file, forceRecap: forceRecap) } }
}

private struct EPUBReaderContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let book: Book; let file: URL; let forceRecap: Bool
    @StateObject private var model: EPUBModel
    @State private var prefs = ReaderPrefs.load()
    @State private var chrome = false
    @State private var sheet: SheetKind?
    @State private var recapPrompt = false
    @State private var speaking = false
    @State private var slider: Double?
    @State private var backCfi: String?
    @State private var confirmRemove: Annotation?

    enum SheetKind: String, Identifiable { case toc, appearance, recap; var id: String { rawValue } }

    init(book: Book, file: URL, forceRecap: Bool) {
        self.book = book; self.file = file; self.forceRecap = forceRecap
        _model = StateObject(wrappedValue: EPUBModel(book: book))
    }

    private var themeName: String { prefs.resolvedTheme(UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light) }
    private var theme: ReaderTheme { .named(themeName) }

    private func prefsJSON() -> String {
        let d: [String: Any] = ["theme": themeName, "font": prefs.font, "size": prefs.size, "lineHeight": prefs.lineHeight, "justify": prefs.justify, "flow": prefs.flow, "spread": prefs.spread]
        return (try? String(data: JSONSerialization.data(withJSONObject: d), encoding: .utf8)) ?? "{}"
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                Text(model.loc?.chapterTitle.isEmpty == false ? model.loc!.chapterTitle : book.title).font(.caption).foregroundStyle(theme.muted).lineLimit(1).frame(height: 34).padding(.horizontal, 60)
                EPUBWebView(model: model, file: file).padding(.horizontal, CGFloat(prefs.margin) * 4)
                footer.frame(height: 30)
            }
            .opacity(model.opened ? 1 : 0)
            if !model.opened {
                VStack(spacing: 14) {
                    if let e = model.error { Text(e).foregroundStyle(.red).multilineTextAlignment(.center); Button("Close") { dismiss() } } else { ProgressView() }
                }
            }
            if chrome { chromeOverlay.transition(.opacity) }
            if let s = model.selection { selectionBar(s) }
            if speaking {
                VStack { Spacer(); SpeechBar(speech: model.speech, prefs: $prefs, onToggle: toggleSpeech, onClose: stopSpeech).padding(.bottom, chrome ? 90 : 24) }
            }
            if recapPrompt {
                VStack { Spacer(); RecapPrompt(book: book, onYes: { recapPrompt = false; sheet = .recap }, onNo: { withAnimation { recapPrompt = false } }).padding(.bottom, 40) }.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(theme.dark ? .dark : .light)
        .statusBarHidden(!chrome)
        .animation(.easeInOut(duration: 0.2), value: chrome)
        .sheet(item: $sheet) { k in
            switch k {
            case .toc: TOCSheet(model: model, onJump: jump)
            case .appearance: AppearanceSheet(prefs: $prefs).presentationDetents([.medium, .large])
            case .recap: RecapSheet(book: book, api: app.api, chapterIndex: model.loc?.index, chapterFraction: model.loc?.frac)
            }
        }
        .confirmationDialog("Remove this highlight?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), presenting: confirmRemove) { a in
            Button("Remove highlight", role: .destructive) { model.remove(a) }
        } message: { a in Text(a.note?.isEmpty == false ? a.note! : a.text) }
        .onAppear(perform: setup)
        .onDisappear { model.session?.stop(); model.speech.pause(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: prefs) { _, p in
            p.save()
            model.js("folio.setPrefs(\(prefsJSON()))")
            model.speech.rate = p.rate; model.speech.voice = p.voice
            UIApplication.shared.isIdleTimerDisabled = p.keepAwake
        }
        .onChange(of: scheme) { model.js("folio.setPrefs(\(prefsJSON()))") }
    }

    private func setup() {
        model.api = app.api
        let s = SessionTracker(bookId: book.id, api: app.api); s.start(); model.session = s
        model.prefsJSON = { prefsJSON() }
        model.speech.rate = prefs.rate; model.speech.voice = prefs.voice
        model.speech.onSentence = { [weak model] i in model?.js("folio.speakIndex(\(i))"); model?.session?.activity() }
        model.speech.onFinished = { [weak model] in model?.js("folio.sectionDone()") }
        model.onCenterTap = { chrome.toggle() }
        model.onHighlightTap = { confirmRemove = $0 }
        model.onOpened = {
            if forceRecap { sheet = .recap }
            else if book.recapOffer { if book.recapMode == "auto" { sheet = .recap } else { withAnimation { recapPrompt = true } } }
        }
        UIApplication.shared.isIdleTimerDisabled = prefs.keepAwake
    }

    private func jump(_ target: String) { backCfi = model.loc?.cfi; sheet = nil; model.js("folio.display(\(EPUBModel.quote(target)))") }
    private func toggleSpeech() {
        if model.speech.playing { model.speech.pause(); model.js("folio.clearSpeak()"); model.session?.playing = false }
        else { model.js("folio.sentences()"); model.session?.playing = true }
    }
    private func stopSpeech() { model.speech.pause(); model.js("folio.clearSpeak()"); speaking = false; model.session?.playing = false }

    private var footer: some View {
        HStack(spacing: 8) {
            if let l = model.loc {
                let left = max(0, l.pages - l.page)
                Text(left > 0 ? "\(left) page\(left == 1 ? "" : "s") left in chapter" : "Last page in chapter")
                Text("·"); Text("\(Int(l.percent * 100))%")
            }
        }.font(.caption2).foregroundStyle(theme.muted)
    }

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                iconButton("chevron.left") { dismiss() }
                iconButton("list.bullet") { sheet = .toc }
                Spacer()
                VStack(spacing: 0) { Text(book.title).font(Theme.display(15)).lineLimit(1); Text(book.authors).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                iconButton("sparkles") { sheet = .recap }
                iconButton(speaking ? "speaker.wave.2.fill" : "speaker.wave.2") { if speaking { stopSpeech() } else { speaking = true; toggleSpeech() } }
                iconButton(model.bookmarkCfi != nil ? "bookmark.fill" : "bookmark") { model.toggleBookmark() }
                iconButton("textformat.size") { sheet = .appearance }
            }
            .padding(.horizontal, 8).padding(.vertical, 6).background(.bar)
            Spacer()
            VStack(spacing: 8) {
                if let b = backCfi {
                    Button { backCfi = nil; model.js("folio.display(\(EPUBModel.quote(b)))") } label: { Label("Back to where you were", systemImage: "arrow.uturn.backward").font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(.thinMaterial, in: Capsule()) }
                }
                HStack(spacing: 12) {
                    Text(slider.map { "\(Int($0 * 100))%" } ?? (model.loc?.chapterTitle ?? "")).font(.caption).lineLimit(1).frame(width: 90, alignment: .leading)
                    Slider(value: Binding(get: { slider ?? model.loc?.percent ?? 0 }, set: { slider = $0 }), in: 0...1) { editing in
                        if !editing, let v = slider { backCfi = model.loc?.cfi; model.js("folio.displayPercent(\(v))"); slider = nil }
                    }.disabled(!model.hasLocations)
                    Text(model.hasLocations ? "\(Int((model.loc?.percent ?? 0) * 100))%" : "…").font(.caption.monospacedDigit()).frame(width: 40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6).background(.bar)
        }
        .foregroundStyle(theme.fg)
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 18)).frame(width: 40, height: 40) }
    }

    private func selectionBar(_ s: Selection) -> some View {
        GeometryReader { g in
            HStack(spacing: 8) {
                ForEach(["yellow", "green", "blue", "pink"], id: \.self) { c in
                    Button { model.highlight(color: c) } label: { Circle().fill(Color(hex: UInt32(EPUBModel.colors[c]!.dropFirst(), radix: 16) ?? 0)).frame(width: 26, height: 26).overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 2)) }
                }
                Button { UIPasteboard.general.string = s.text; model.selection = nil; model.js("folio.clearSelection()") } label: { Image(systemName: "doc.on.doc").frame(width: 30, height: 26) }
            }
            .padding(8).background(Color(hex: 0x1e1f23), in: Capsule()).foregroundStyle(.white).shadow(radius: 10)
            .position(x: min(max(s.point.x + CGFloat(prefs.margin) * 4, 120), g.size.width - 120), y: max(s.point.y + 34 - 30, 40))
        }
    }
}

// MARK: - Sheets

struct TOCSheet: View {
    @ObservedObject var model: EPUBModel
    let onJump: (String) -> Void
    @State private var tab = 0
    var body: some View {
        NavigationStack {
            List {
                Picker("", selection: $tab) { Text("Chapters").tag(0); Text("Bookmarks").tag(1); Text("Highlights").tag(2) }.pickerStyle(.segmented).listRowBackground(Color.clear)
                switch tab {
                case 0:
                    let cur = model.toc.last { ($0.index ?? Int.max) <= (model.loc?.index ?? -1) }
                    ForEach(model.toc) { t in
                        Button { onJump(t.href) } label: { Text(t.label).padding(.leading, CGFloat(t.depth) * 16).foregroundStyle(t == cur ? Theme.accent : .primary).fontWeight(t == cur ? .semibold : .regular) }
                    }
                case 1:
                    let bms = model.annotations.filter { $0.kind == "bookmark" }
                    if bms.isEmpty { Text("Tap the bookmark icon to save your place.").foregroundStyle(.secondary) }
                    ForEach(bms) { a in Button { onJump(a.locator) } label: { Text(a.text) } }.onDelete { i in i.map { bms[$0] }.forEach(model.remove) }
                default:
                    let hls = model.annotations.filter { $0.kind == "highlight" }
                    if hls.isEmpty { Text("Select text while reading to highlight it.").foregroundStyle(.secondary) }
                    if !hls.isEmpty {
                        ShareLink(item: exportMarkdown(hls)) { Label("Export as Markdown", systemImage: "square.and.arrow.up") }
                    }
                    ForEach(hls) { a in
                        Button { onJump(a.locator) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(a.text).font(.system(.body, design: .serif)).padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(Color(hex: UInt32(EPUBModel.colors[a.color ?? "yellow"]!.dropFirst(), radix: 16) ?? 0)).frame(width: 3) }
                                if let n = a.note, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary) }
                                Text(a.chapter_title ?? "").font(.caption2).foregroundStyle(.tertiary)
                            }.foregroundStyle(.primary)
                        }
                    }.onDelete { i in i.map { hls[$0] }.forEach(model.remove) }
                }
            }
            .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
        }
    }
    func exportMarkdown(_ hls: [Annotation]) -> String {
        var md = "# \(model.book.title)\n*\(model.book.authors)*\n"; var ch: String?
        for a in hls {
            if let c = a.chapter_title, !c.isEmpty, c != ch { ch = c; md += "\n## \(c)\n" }
            md += "\n> \(a.text)\n"
            if let n = a.note, !n.isEmpty { md += "\n\(n)\n" }
        }
        return md
    }
}

struct AppearanceSheet: View {
    @Binding var prefs: ReaderPrefs
    var pdf = false
    var pdfInvert: Binding<Bool>? = nil
    var body: some View {
        NavigationStack {
            Form {
                Section("Theme") {
                    HStack(spacing: 10) {
                        swatch("auto", bg: LinearGradient(colors: [Color(hex: 0xfbf8f1), Color(hex: 0x131313)], startPoint: .topLeading, endPoint: .bottomTrailing), fg: .gray, label: "A")
                        ForEach(ReaderTheme.all, id: \.0) { id, _ in let t = ReaderTheme.named(id); swatch(id, bg: LinearGradient(colors: [t.bg], startPoint: .top, endPoint: .bottom), fg: t.fg, label: "Aa") }
                    }.padding(.vertical, 4)
                }
                if !pdf {
                    Section("Font") {
                        Picker("Font", selection: $prefs.font) { ForEach(readerFonts, id: \.id) { f in Text(f.label).font(f.font).tag(f.id) } }.pickerStyle(.navigationLink)
                        Stepper("Size \(prefs.size)%", value: $prefs.size, in: 60...220, step: 6)
                        Stepper(String(format: "Line spacing %.1f", prefs.lineHeight), value: $prefs.lineHeight, in: 1.1...2.4, step: 0.1)
                        Stepper("Margins \(prefs.margin)", value: $prefs.margin, in: 0...12)
                        Toggle("Justify text", isOn: $prefs.justify)
                    }
                    Section("Layout") {
                        Picker("Layout", selection: $prefs.flow) { Text("Pages").tag("paginated"); Text("Scroll").tag("scrolled") }.pickerStyle(.segmented)
                        Toggle("Two pages when wide", isOn: Binding(get: { prefs.spread != "none" }, set: { prefs.spread = $0 ? "auto" : "none" }))
                    }
                }
                Section {
                    if let pdfInvert { Toggle("Darken pages in dark themes", isOn: pdfInvert) }
                    Toggle("Keep screen awake", isOn: $prefs.keepAwake)
                }
            }
            .navigationTitle("Appearance").navigationBarTitleDisplayMode(.inline)
        }
    }
    func swatch<S: ShapeStyle>(_ id: String, bg: S, fg: Color, label: String) -> some View {
        Button { prefs.theme = id } label: {
            Text(label).font(.system(size: 14, weight: .semibold, design: .serif)).foregroundStyle(fg).frame(width: 42, height: 42).background(bg, in: Circle())
                .overlay(Circle().strokeBorder(prefs.theme == id ? Theme.accent : Color.secondary.opacity(0.3), lineWidth: prefs.theme == id ? 3 : 1))
        }.buttonStyle(.plain)
    }
}
