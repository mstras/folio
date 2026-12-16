import SwiftUI
import AVFoundation

// MARK: - Preferences

struct ReaderPrefs: Codable, Equatable {
    var theme = "auto"; var font = "newyork"; var size = 108; var lineHeight = 1.6; var margin = 5
    var justify = true; var flow = "paginated"; var spread = "auto"; var rate: Float = 0.5; var voice = ""; var keepAwake = true

    static func load() -> ReaderPrefs { (UserDefaults.standard.data(forKey: "readerPrefs")).flatMap { try? JSONDecoder().decode(ReaderPrefs.self, from: $0) } ?? ReaderPrefs() }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "readerPrefs") } }

    /// Resolved theme name: auto follows the system appearance and switches to night after 8pm.
    func resolvedTheme(_ scheme: ColorScheme) -> String {
        guard theme == "auto" else { return theme }
        let h = Calendar.current.component(.hour, from: .now)
        return scheme == .dark || h >= 20 || h < 7 ? "night" : "paper"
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
    var body: some View {
        if let file { content(file) } else {
            VStack(spacing: 16) {
                CoverView(path: book.coverUrl, title: book.title, author: book.authors).frame(width: 130)
                if let error { Text(error).foregroundStyle(.red).multilineTextAlignment(.center); Button("Close") { dismiss() } }
                else { ProgressView(value: progress).frame(width: 180).tint(Theme.accent); Text(progress > 0 ? "Downloading… \(Int(progress * 100))%" : "Opening…").font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
            .task {
                guard let api = model.api else { return }
                do { file = try await api.download(book) { p in Task { @MainActor in progress = p } } } catch { self.error = error.localizedDescription }
            }
        }
    }
}
