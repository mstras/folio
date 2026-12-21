import SwiftUI
import AVFoundation

// MARK: - Preferences

struct ReaderPreset: Codable, Equatable, Identifiable {
    var name: String; var theme: String; var font: String; var size: Int; var sizeLandscape: Int?; var lineHeight: Double; var margin: Int; var justify: Bool; var texture: Bool; var publisherStyles: Bool
    var id: String { name }
}

struct ReaderPrefs: Codable, Equatable {
    var theme = "auto"; var font = "newyork"; var size = 108; var sizeLandscape: Int? = nil; var lineHeight = 1.6; var margin = 5
    var justify = true; var flow = "paginated"; var spread = "auto"; var rate: Float = 0.5; var voice = ""; var keepAwake = true
    var texture = false; var lineGuide = false; var publisherStyles = false; var pageAnim = "curl"; var orientationLock = "auto"
    var presets: [ReaderPreset] = []
    var comicFit = "page"; var comicRTL = false

    init() {}
    // Decode field by field so preferences saved by older versions keep working when new options are added.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); var p = ReaderPrefs()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        p.theme = v(.theme, p.theme); p.font = v(.font, p.font); p.size = v(.size, p.size); p.sizeLandscape = try? c.decodeIfPresent(Int.self, forKey: .sizeLandscape)
        p.lineHeight = v(.lineHeight, p.lineHeight); p.margin = v(.margin, p.margin); p.justify = v(.justify, p.justify); p.flow = v(.flow, p.flow)
        p.spread = v(.spread, p.spread); p.rate = v(.rate, p.rate); p.voice = v(.voice, p.voice); p.keepAwake = v(.keepAwake, p.keepAwake)
        p.texture = v(.texture, p.texture); p.lineGuide = v(.lineGuide, p.lineGuide); p.publisherStyles = v(.publisherStyles, p.publisherStyles)
        p.pageAnim = v(.pageAnim, p.pageAnim); p.orientationLock = v(.orientationLock, p.orientationLock); p.presets = v(.presets, p.presets)
        p.comicFit = v(.comicFit, p.comicFit); p.comicRTL = v(.comicRTL, p.comicRTL)
        self = p
    }

    static func load() -> ReaderPrefs { (UserDefaults.standard.data(forKey: "readerPrefs")).flatMap { try? JSONDecoder().decode(ReaderPrefs.self, from: $0) } ?? ReaderPrefs() }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "readerPrefs") } }

    /// Resolved theme name: auto follows the system appearance and switches to night after 8pm.
    func resolvedTheme(_ scheme: ColorScheme) -> String {
        guard theme == "auto" else { return theme }
        let h = Calendar.current.component(.hour, from: .now)
        return scheme == .dark || h >= 20 || h < 7 ? "night" : "paper"
    }
    mutating func apply(_ p: ReaderPreset) { theme = p.theme; font = p.font; size = p.size; sizeLandscape = p.sizeLandscape; lineHeight = p.lineHeight; margin = p.margin; justify = p.justify; texture = p.texture; publisherStyles = p.publisherStyles }
    func preset(named n: String) -> ReaderPreset { .init(name: n, theme: theme, font: font, size: size, sizeLandscape: sizeLandscape, lineHeight: lineHeight, margin: margin, justify: justify, texture: texture, publisherStyles: publisherStyles) }
}

/// Paper grain over the page colour.
struct PaperTexture: View {
    var body: some View {
        if let img = UIImage(named: "paper-grain") { Image(uiImage: img).resizable(resizingMode: .tile).allowsHitTesting(false).ignoresSafeArea() }
    }
}

/// A reading band that dims the lines above and below.
struct LineGuide: View {
    let bg: Color; let accent: Color
    var body: some View {
        GeometryReader { g in
            let y = g.size.height * 0.38, h: CGFloat = 46
            VStack(spacing: 0) {
                bg.opacity(0.55).frame(height: max(0, y - h / 2))
                Rectangle().fill(.clear).frame(height: h).overlay(alignment: .top) { accent.opacity(0.45).frame(height: 1) }.overlay(alignment: .bottom) { accent.opacity(0.45).frame(height: 1) }
                bg.opacity(0.55)
            }
        }.allowsHitTesting(false)
    }
}

/// Locks the interface orientation while the reader is open (Settings → reader → Orientation).
enum OrientationLock {
    @MainActor static var mask: UIInterfaceOrientationMask = .all
    @MainActor static func set(_ mode: String) {
        mask = mode == "portrait" ? .portrait : mode == "landscape" ? .landscape : .all
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

struct ReaderTheme {
    let bg: Color; let fg: Color; let muted: Color; let dark: Bool
    static func named(_ n: String) -> ReaderTheme {
        switch n {
        case "sepia": return .init(bg: Color(hex: 0xf2e7d0), fg: Color(hex: 0x3f3121), muted: Color(hex: 0x8b7457), dark: false)
        case "dusk": return .init(bg: Color(hex: 0x2a2a2f), fg: Color(hex: 0xdcd6cb), muted: Color(hex: 0x8f8a82), dark: true)
        case "night": return .init(bg: Color(hex: 0x131313), fg: Color(hex: 0xcdc6b8), muted: Color(hex: 0x77726a), dark: true)
        case "oled": return .init(bg: .black, fg: Color(hex: 0xb4ad9f), muted: Color(hex: 0x615d57), dark: true)
        default: return .init(bg: Color(hex: 0xfbf8f1), fg: Color(hex: 0x24211c), muted: Color(hex: 0x8d857a), dark: false)
        }
    }
    static let all: [(String, String)] = [("paper", "Paper"), ("sepia", "Sepia"), ("dusk", "Dusk"), ("night", "Night"), ("oled", "Black")]
}

let readerFonts: [(id: String, label: String, font: Font)] = [
    ("publisher", "Original", .system(.body)), ("newyork", "New York", .system(.body, design: .serif)), ("literata", "Literata", .custom("Georgia", size: 17)),
    ("georgia", "Georgia", .custom("Georgia", size: 17)), ("charter", "Charter", .custom("Charter", size: 17)), ("sans", "San Francisco", .system(.body)),
    ("atkinson", "Atkinson", .system(.body, design: .rounded)), ("opendyslexic", "OpenDyslexic", .system(.body, design: .rounded)),
]

// MARK: - Reading session tracking

@MainActor final class SessionTracker {
    let bookId: String; let mode: String; let api: APIClient?
    private let id = UUID().uuidString; private let started = Date(); private let day = AppModel.today
    private var seconds = 0; private var pages = 0; private var pStart: Double?; private var pEnd = 0.0
    private var lastActive = Date(); private var timer: Timer?; var playing = false; private var sent = 0

    init(bookId: String, mode: String = "read", api: APIClient?) { self.bookId = bookId; self.mode = mode; self.api = api }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if UIApplication.shared.applicationState == .active || self.playing, self.playing || Date().timeIntervalSince(self.lastActive) < 180 { self.seconds += 1 }
                if self.seconds > 0 && self.seconds % 30 == 0 { self.flush() }
            }
        }
    }
    func activity() { lastActive = Date() }
    func page() { pages += 1; activity() }
    func progress(_ p: Double) { if pStart == nil { pStart = p }; pEnd = p; activity() }
    func stop() { timer?.invalidate(); flush() }
    func flush() {
        guard seconds >= 10, seconds != sent, let api else { return }
        sent = seconds
        struct Body: Encodable { let id, bookId, day: String; let startedAt: Double; let seconds, pages: Int; let percentStart, percentEnd: Double; let mode: String }
        let b = Body(id: id, bookId: bookId, day: day, startedAt: started.timeIntervalSince1970 * 1000, seconds: seconds, pages: pages, percentStart: pStart ?? pEnd, percentEnd: pEnd, mode: mode)
        Task { _ = try? await api.send("/api/sessions", method: "POST", body: b, as: OK.self) }
    }
}

// MARK: - Speech

@MainActor final class Speech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var playing = false
    private let synth = AVSpeechSynthesizer()
    private var queue: [String] = []; private var index = 0
    var onSentence: ((Int) -> Void)?
    var onFinished: (() -> Void)?
    var rate: Float = 0.5; var voice: String = ""

    override init() { super.init(); synth.delegate = self }
    func load(_ sentences: [String]) { synth.stopSpeaking(at: .immediate); queue = sentences; index = 0 }
    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        playing = true; speakNext()
    }
    func pause() { playing = false; synth.stopSpeaking(at: .immediate) }
    private func speakNext() {
        guard playing else { return }
        guard index < queue.count else { onFinished?(); return }
        let u = AVSpeechUtterance(string: queue[index])
        u.rate = rate
        u.voice = AVSpeechSynthesisVoice(identifier: voice) ?? AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier ?? "en")
        synth.speak(u)
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { Task { @MainActor in self.onSentence?(self.index) } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in guard self.playing else { return }; self.index += 1; self.speakNext() } }
    static var voices: [AVSpeechSynthesisVoice] {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }.sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }
}

struct SpeechBar: View {
    @ObservedObject var speech: Speech
    @Binding var prefs: ReaderPrefs
    let onToggle: () -> Void; let onClose: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) { Image(systemName: speech.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 46, height: 46).background(Theme.accent, in: Circle()).foregroundStyle(.black) }
            Menu {
                Picker("Voice", selection: $prefs.voice) { Text("Default").tag(""); ForEach(Speech.voices, id: \.identifier) { Text($0.name + ($0.quality == .premium ? " (Premium)" : $0.quality == .enhanced ? " (Enhanced)" : "")).tag($0.identifier) } }
            } label: { Image(systemName: "person.wave.2").frame(width: 36, height: 36) }
            Menu {
                Picker("Speed", selection: $prefs.rate) { ForEach([Float(0.4), 0.45, 0.5, 0.55, 0.6], id: \.self) { Text(String(format: "%.1f×", $0 / 0.5)).tag($0) } }
            } label: { Text(String(format: "%.1f×", prefs.rate / 0.5)).font(.subheadline.monospacedDigit()).frame(width: 44, height: 36) }
            Button(action: onClose) { Image(systemName: "xmark").frame(width: 36, height: 36) }
        }
        .padding(6).padding(.trailing, 4).background(.regularMaterial, in: Capsule()).shadow(radius: 12, y: 6)
    }
}

// MARK: - Story so far

struct RecapPrompt: View {
    let book: Book; let onYes: () -> Void; let onNo: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles").font(.title3).foregroundStyle(Theme.accent).frame(width: 40, height: 40).background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome back").font(Theme.display(18))
                    Text("You're \(Int(book.progress.percent * 100))% into *\(book.title)*. Want a quick recap of the story so far? It only covers what you've already read.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack { Spacer(); Button("Just keep reading", action: onNo).font(.subheadline.weight(.semibold)).padding(.horizontal, 12)
                Button(action: onYes) { Label("Catch me up", systemImage: "sparkles").font(.subheadline.bold()).padding(.horizontal, 14).padding(.vertical, 9) }.background(Theme.accent, in: Capsule()).foregroundStyle(.black) }
        }
        .padding(18).background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 30, y: 14)
        .environment(\.colorScheme, .dark).padding(.horizontal, 14)
        .task { try? await Task.sleep(for: .seconds(20)); onNo() }
    }
}

struct RecapSheet: View {
    let book: Book; let api: APIClient?; let chapterIndex: Int?; let chapterFraction: Double?
    @Environment(\.dismiss) private var dismiss
    @State private var job: RecapJob?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label("STORY SO FAR", systemImage: "sparkles").font(.caption.weight(.semibold)).kerning(1).foregroundStyle(Theme.accent)
                    Text(book.title).font(Theme.display(28))
                    if let error { Text(error).foregroundStyle(.red) }
                    else if let r = job?.result, job?.status == "done" { RecapMarkdown(text: r) }
                    else {
                        VStack(spacing: 12) {
                            ShelfLoader(size: 34)
                            Text(job?.stage ?? "Getting ready…").foregroundStyle(.secondary)
                            if let t = job?.total, t > 1 { ProgressView(value: Double(job?.done ?? 0), total: Double(t)).frame(width: 200); Text("Long books take a minute the first time.").font(.caption).foregroundStyle(.tertiary) }
                        }.frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    Text("Based only on pages you've read. No spoilers.").font(.caption).foregroundStyle(.tertiary).padding(.top, 8)
                }.padding(24)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Continue reading") { dismiss() }.bold() } }
        }
        .presentationDetents([.large])
        .task {
            guard let api else { return }
            struct Pos: Encodable { let chapterIndex: Int?; let chapterFraction: Double? }
            do {
                let ref: JobRef = try await api.send("/api/books/\(book.id)/recap", method: "POST", body: Pos(chapterIndex: chapterIndex, chapterFraction: chapterFraction))
                while !Task.isCancelled {
                    let j: RecapJob = try await api.send("/api/recap/\(ref.jobId)")
                    job = j
                    if j.status == "error" { error = j.error; break }
                    if j.status != "running" { break }
                    try await Task.sleep(for: .seconds(1.5))
                }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RecapMarkdown: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") {
                    Text(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)).font(Theme.display(19)).padding(.top, 10)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(Theme.accent); Text(md(String(line.dropFirst(2)))) }
                } else if !line.isEmpty {
                    Text(md(line)).lineSpacing(4)
                }
            }
        }
    }
    func md(_ s: String) -> AttributedString { (try? AttributedString(markdown: s)) ?? AttributedString(s) }
}

// MARK: - Container

struct ReaderContainer: View {
    let book: Book; let forceRecap: Bool
    var body: some View {
        switch book.format {
        case "epub": EPUBReaderView(book: book, forceRecap: forceRecap)
        case "pdf": PDFReaderView(book: book, forceRecap: forceRecap)
        case "audio": AudioPlayerView(book: book)
        case "cbz", "cbr": ComicReaderView(book: book)
        default: UnsupportedView(book: book)
        }
    }
}

struct UnsupportedView: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ContentUnavailableView { Label("Can't open this format", systemImage: "doc.questionmark") } description: { Text("Folio can't read \(book.format.uppercased()) files yet.") } actions: { Button("Close") { dismiss() } }
    }
}

/// Downloads the file with a progress UI, then shows content.
struct DownloadGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @ViewBuilder let content: (URL) -> Content
    @State private var file: URL?
    @State private var progress = 0.0
    @State private var error: String?
    @State private var attempt = 0
    var body: some View {
        if let file { content(file) } else {
            VStack(spacing: 16) {
                CoverView(path: book.coverUrl, title: book.title, author: book.authors).frame(width: 130)
                if let error {
                    Text(error).foregroundStyle(.red).multilineTextAlignment(.center)
                    HStack(spacing: 14) {
                        Button("Close") { dismiss() }
                        Button("Try again") { self.error = nil; progress = 0; attempt += 1 }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                    }
                } else {
                    ProgressView(value: progress).frame(width: 180).tint(Theme.accent)
                    Text(progress > 0 ? "Downloading… \(Int(progress * 100))%" : "Opening…").font(.footnote).foregroundStyle(.secondary)
                    Button("Cancel") { dismiss() }.font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
                }
            }
            .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
            .task(id: attempt) {
                guard let api = model.api else { return }
                do { file = try await api.download(book) { p in Task { @MainActor in progress = p } } }
                catch is CancellationError {}
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

// MARK: - Characters

struct CharactersSheet: View {
    let book: Book; let api: APIClient?; let chapterIndex: Int?; let chapterFraction: Double?
    @Environment(\.dismiss) private var dismiss
    @State private var job: RecapJob?
    @State private var error: String?
    private var list: [BookCharacter] { (job?.result?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([BookCharacter].self, from: $0) } ?? [] }
    var body: some View {
        NavigationStack {
            List {
                Section { Text("Everyone you've met so far\(book.series.map { $0.isEmpty ? "" : ", including earlier books in \($0)" } ?? ""). No spoilers past your page.").font(.footnote).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                else if job?.status != "done" { HStack { Spacer(); VStack(spacing: 10) { ShelfLoader(size: 30); Text(job?.stage ?? "Reading…").font(.footnote).foregroundStyle(.secondary) }; Spacer() }.padding(.vertical, 30) }
                else {
                    ForEach(list) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(c.name).font(Theme.display(17))
                                if !c.role.isEmpty { Text(c.role).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
                                if c.fromEarlierBook { Text("Earlier book").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.card, in: Capsule()) }
                            }
                            if !c.aka.isEmpty { Text("Also: \(c.aka)").font(.caption).foregroundStyle(.tertiary) }
                            Text(c.description).font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Characters").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            guard let api else { return }
            struct Pos: Encodable { let chapterIndex: Int?; let chapterFraction: Double? }
            do {
                let ref: JobRef = try await api.send("/api/books/\(book.id)/characters", method: "POST", body: Pos(chapterIndex: chapterIndex, chapterFraction: chapterFraction))
                while !Task.isCancelled {
                    let j: RecapJob = try await api.send("/api/recap/\(ref.jobId)"); job = j
                    if j.status == "error" { error = j.error; break }
                    if j.status != "running" { break }
                    try await Task.sleep(for: .seconds(1.5))
                }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Dictionary

/// Apple's built-in dictionary when it knows the word; otherwise Folio's server lookup (with AI context fallback).
struct DefineSheet: View {
    let word: String; let context: String; let api: APIClient?
    @State private var def: Definition?
    @State private var error: String?
    private var systemHas: Bool { UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: word) }
    var body: some View {
        if systemHas { SystemDictionary(term: word).ignoresSafeArea() }
        else {
            NavigationStack {
                List {
                    if let def {
                        if !def.phonetic.isEmpty { Text(def.phonetic).foregroundStyle(.secondary) }
                        ForEach(def.meanings, id: \.self) { m in
                            Section(m.partOfSpeech) { ForEach(m.definitions, id: \.self) { Text($0) } }
                        }
                        if def.source == "ai" { Text("Explained by AI from the sentence around it.").font(.caption).foregroundStyle(.tertiary) }
                    } else if let error { Text(error).foregroundStyle(.secondary) }
                    else { HStack { Spacer(); ShelfLoader(); Spacer() }.padding(.vertical, 24) }
                }
                .navigationTitle(word).navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
            .task {
                guard let api else { return }
                let q = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
                do { def = try await api.send("/api/define?word=\(q(word))&context=\(q(context))&lang=\(Locale.current.language.languageCode?.identifier ?? "en")") }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

private struct SystemDictionary: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_ vc: UIReferenceLibraryViewController, context: Context) {}
}
