import SwiftUI

struct AudioPlayerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @ObservedObject private var engine = AudioEngine.shared
    @State private var sleepMinutes: Int?
    @State private var sleepTask: Task<Void, Never>?
    @State private var scrubTime: Double?

    var body: some View {
        let shownTime = scrubTime ?? engine.time
        VStack(spacing: 24) {
            HStack { Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3).frame(width: 44, height: 44) }.accessibilityLabel("Close"); Spacer() }
            Spacer(minLength: 0)
            CoverView(path: book.coverUrl, title: book.title, author: book.authors).frame(maxWidth: 260)
            VStack(spacing: 4) {
                Text(book.title).font(Theme.display(24)).multilineTextAlignment(.center)
                Text(book.authors).foregroundStyle(.secondary)
                if book.fromAudiobookshelf { Text("Progress syncs with Audiobookshelf").font(.caption).foregroundStyle(.tertiary) }
            }
            if let e = engine.error { Text(e).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { shownTime }, set: { scrubTime = $0 }), in: 0...max(engine.duration, 1)) { editing in
                    if !editing, let t = scrubTime { engine.seek(t); scrubTime = nil }
                }.disabled(engine.duration <= 0)
                HStack { Text(fmt(shownTime)); Spacer(); Text("-" + fmt(engine.duration - shownTime)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 36) {
                Button { engine.skip(-30) } label: { Image(systemName: "gobackward.30").font(.title) }.accessibilityLabel("Back 30 seconds")
                Button { engine.toggle() } label: {
                    Group { if engine.loading { ShelfLoader(size: 30) } else { Image(systemName: engine.playing ? "pause.fill" : "play.fill").font(.system(size: 30)) } }
                        .frame(width: 76, height: 76).background(Theme.accent, in: Circle()).foregroundStyle(.black)
                }.accessibilityLabel(engine.playing ? "Pause" : "Play")
                Button { engine.skip(30) } label: { Image(systemName: "goforward.30").font(.title) }.accessibilityLabel("Forward 30 seconds")
            }
            HStack(spacing: 12) {
                Menu { Picker("Speed", selection: $engine.rate) { ForEach([Float(0.8), 1, 1.1, 1.2, 1.3, 1.5, 1.75, 2], id: \.self) { Text(String(format: "%g×", $0)).tag($0) } } } label: { Label(String(format: "%g×", engine.rate), systemImage: "speedometer").padding(.horizontal, 14).padding(.vertical, 9).background(Theme.card, in: Capsule()) }
                Menu {
                    Button("Off") { setSleep(nil) }
                    ForEach([10, 15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) minutes") { setSleep(m) } }
                } label: { Label(sleepMinutes.map { "\($0)m" } ?? "Sleep", systemImage: "moon.zzz").padding(.horizontal, 14).padding(.vertical, 9).background(Theme.card, in: Capsule()) }
            }.font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .task {
            guard let api = app.api else { return }
            await engine.load(book, api: api)
            LiveActivityManager.shared.start(book: book, percent: book.progress.percent, detail: "Listening", minutesToday: app.stats?.today.minutes ?? 0, goal: app.stats?.today.goal ?? 20, playing: engine.playing)
        }
        .onDisappear { sleepTask?.cancel(); engine.saveProgress(force: true); engine.detachFromScreen(); if !engine.carPlayConnected { LiveActivityManager.shared.end() } }
    }
    private func setSleep(_ m: Int?) {
        sleepTask?.cancel(); sleepMinutes = m
        guard let m else { return }
        sleepTask = Task { try? await Task.sleep(for: .seconds(m * 60)); if !Task.isCancelled { engine.pause(); sleepMinutes = nil } }
    }
    private func fmt(_ s: Double) -> String { let s = Int(max(0, s.isFinite ? s : 0)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}
