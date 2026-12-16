import SwiftUI
import AVFoundation
import MediaPlayer

struct AudioPlayerView: View {
    let book: Book
    var body: some View { DownloadGate(book: book) { file in AudioContent(book: book, file: file) } }
}

@MainActor private final class AudioModel: ObservableObject {
    let player: AVPlayer
    @Published var time = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var rate: Float = UserDefaults.standard.object(forKey: "audioRate") as? Float ?? 1 { didSet { UserDefaults.standard.set(rate, forKey: "audioRate"); if playing { player.rate = rate } } }
    private var observer: Any?
    private var lastSave = Date.distantPast
    var save: ((Double, Double) -> Void)?
    var onPlaying: ((Bool) -> Void)?

    init(file: URL, start: Double) {
        player = AVPlayer(url: file)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds
                if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
                if Date().timeIntervalSince(self.lastSave) > 15, self.playing { self.lastSave = Date(); self.save?(self.time, self.duration) }
                self.updateNowPlaying()
            }
        }
        if start > 5 { player.seek(to: CMTime(seconds: start - 5, preferredTimescale: 600)) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        rc.pauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        rc.skipBackwardCommand.preferredIntervals = [30]; rc.skipForwardCommand.preferredIntervals = [30]
        rc.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(-30); return .success }
        rc.skipForwardCommand.addTarget { [weak self] _ in self?.skip(30); return .success }
    }
    func toggle() {
        if playing { player.pause(); playing = false; save?(time, duration) }
        else { try? AVAudioSession.sharedInstance().setActive(true); player.playImmediately(atRate: rate); playing = true }
        onPlaying?(playing)
    }
    func skip(_ s: Double) { seek(max(0, time + s)) }
    func seek(_ t: Double) { player.seek(to: CMTime(seconds: t, preferredTimescale: 600)); time = t }
    func stop() { if playing { toggle() }; if let observer { player.removeTimeObserver(observer) }; MPRemoteCommandCenter.shared().playCommand.removeTarget(nil); MPRemoteCommandCenter.shared().pauseCommand.removeTarget(nil); MPRemoteCommandCenter.shared().skipBackwardCommand.removeTarget(nil); MPRemoteCommandCenter.shared().skipForwardCommand.removeTarget(nil) }
    var title = ""; var artist = ""; var artwork: UIImage?
    func updateNowPlaying() {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: artist, MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: time, MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0]
        if let a = artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: a.size) { _ in a } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

private struct AudioContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let book: Book; let file: URL
    @StateObject private var model: AudioModel
    @State private var sleepMinutes: Int?
    @State private var sleepTask: Task<Void, Never>?
    @State private var session: SessionTracker?

    init(book: Book, file: URL) { self.book = book; self.file = file; _model = StateObject(wrappedValue: AudioModel(file: file, start: Double(book.progress.locator) ?? 0)) }

    var body: some View {
        VStack(spacing: 24) {
            HStack { Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3).frame(width: 44, height: 44) }; Spacer() }
            Spacer(minLength: 0)
            CoverView(path: book.coverUrl, title: book.title, author: book.authors).frame(maxWidth: 260)
            VStack(spacing: 4) { Text(book.title).font(Theme.display(24)).multilineTextAlignment(.center); Text(book.authors).foregroundStyle(.secondary) }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { model.time }, set: { model.seek($0) }), in: 0...max(model.duration, 1))
                HStack { Text(fmt(model.time)); Spacer(); Text("-" + fmt(model.duration - model.time)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 36) {
                Button { model.skip(-30) } label: { Image(systemName: "gobackward.30").font(.title) }
                Button { model.toggle() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 30)).frame(width: 76, height: 76).background(Theme.accent, in: Circle()).foregroundStyle(.black) }
                Button { model.skip(30) } label: { Image(systemName: "goforward.30").font(.title) }
            }
            HStack(spacing: 12) {
                Menu { Picker("Speed", selection: $model.rate) { ForEach([Float(0.8), 1, 1.1, 1.2, 1.3, 1.5, 1.75, 2], id: \.self) { Text(String(format: "%g×", $0)).tag($0) } } } label: { Label(String(format: "%g×", model.rate), systemImage: "speedometer").padding(.horizontal, 14).padding(.vertical, 9).background(Theme.card, in: Capsule()) }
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
        .onAppear {
            let s = SessionTracker(bookId: book.id, mode: "listen", api: app.api); s.start(); session = s
            model.title = book.title; model.artist = book.authors
            model.onPlaying = { s.playing = $0 }
            model.save = { [api = app.api, id = book.id] t, d in
                guard let api, d > 0 else { return }
                struct P: Encodable { let locator: String; let percent: Double }
                Task { _ = try? await api.send("/api/books/\(id)/progress", method: "PUT", body: P(locator: String(t), percent: t / d), as: OK.self) }
                s.progress(t / d)
            }
            Task { if let api = app.api, !book.coverUrl.isEmpty { model.artwork = await ImageCache.shared.image(book.coverUrl, api: api) } }
        }
        .onDisappear { model.save?(model.time, model.duration); model.stop(); session?.stop() }
    }
    private func setSleep(_ m: Int?) {
        sleepTask?.cancel(); sleepMinutes = m
        guard let m else { return }
        sleepTask = Task { try? await Task.sleep(for: .seconds(m * 60)); if !Task.isCancelled { if model.playing { model.toggle() }; sleepMinutes = nil } }
    }
    private func fmt(_ s: Double) -> String { let s = Int(max(0, s.isFinite ? s : 0)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}
