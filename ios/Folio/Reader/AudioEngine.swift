import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// App-wide audiobook player. Plays one file or a list of server tracks as one continuous timeline,
/// keeps playing in the background and from CarPlay, and syncs progress to the Folio server.
@MainActor final class AudioEngine: ObservableObject {
    static let shared = AudioEngine()

    @Published private(set) var book: Book?
    @Published private(set) var playing = false
    @Published private(set) var time = 0.0          // position across all tracks
    @Published private(set) var duration = 0.0
    @Published private(set) var loading = false
    @Published var error: String?
    @Published var rate: Float = UserDefaults.standard.object(forKey: "audioRate") as? Float ?? 1 {
        didSet { UserDefaults.standard.set(rate, forKey: "audioRate"); if playing { player.rate = rate } }
    }
    var api: APIClient?
    var carPlayConnected = false
    private var session: SessionTracker?

    private let player = AVPlayer()
    private var tracks: [(url: URL, start: Double, duration: Double)] = []
    private var trackIndex = 0
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var lastSave = Date.distantPast
    private var artwork: UIImage?

    private init() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        rc.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        rc.skipBackwardCommand.preferredIntervals = [30]; rc.skipForwardCommand.preferredIntervals = [30]
        rc.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(-30); return .success }
        rc.skipForwardCommand.addTarget { [weak self] _ in self?.skip(30); return .success }
        rc.changePlaybackPositionCommand.addTarget { [weak self] e in self?.seek((e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0); return .success }
    }

    /// Loads a book (no-op if it's already loaded) and optionally starts playing.
    func load(_ book: Book, api: APIClient, autoplay: Bool = false) async {
        if self.book?.id == book.id { if autoplay { play() }; return }
        saveProgress()
        session?.stop()
        self.api = api; self.book = book; loading = true; error = nil; time = 0; duration = 0; tracks = []
        do {
            if book.fromAudiobookshelf {
                let r: TracksResponse = try await api.send("/api/books/\(book.id)/tracks")
                let tok = api.isLocal || api.token.isEmpty ? "" : "?token=\(api.token)"
                tracks = r.tracks.map { (api.url($0.url + tok), $0.startOffset, $0.duration) }
            } else {
                let file = try await api.download(book) { _ in }
                let d = try await AVURLAsset(url: file).load(.duration).seconds
                tracks = [(file, 0, d.isFinite ? d : 0)]
            }
            duration = tracks.reduce(0) { $0 + $1.duration }
            let start = max(0, (Double(book.progress.locator) ?? 0) - 5)
            setTrack(for: start)
            loading = false
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            let s = SessionTracker(bookId: book.id, mode: "listen", api: api); s.start(); session = s
            if !book.coverUrl.isEmpty { artwork = await ImageCache.shared.image(book.coverUrl, api: api) }
            updateNowPlaying()
            if autoplay { play() }
        } catch { self.error = error.localizedDescription; loading = false }
    }

    private func setTrack(for global: Double) {
        guard !tracks.isEmpty else { return }
        let i = tracks.lastIndex { $0.start <= global } ?? 0
        if i != trackIndex || player.currentItem == nil {
            trackIndex = i
            player.replaceCurrentItem(with: AVPlayerItem(url: tracks[i].url))
        }
        player.seek(to: CMTime(seconds: max(0, global - tracks[i].start), preferredTimescale: 600))
        time = global
    }

    func play() {
        guard book != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.playImmediately(atRate: rate); playing = true; session?.playing = true
        LiveActivityManager.shared.update(playing: true, force: true); updateNowPlaying()
    }
    func pause() {
        player.pause(); playing = false; session?.playing = false; saveProgress(force: true)
        LiveActivityManager.shared.update(playing: false, force: true); updateNowPlaying()
    }
    func toggle() { playing ? pause() : play() }
    func skip(_ s: Double) { seek(min(max(0, time + s), max(duration - 1, 0))) }
    func seek(_ t: Double) { let was = playing; setTrack(for: t); if was { player.rate = rate }; updateNowPlaying() }

    /// Closes the player screen: audio keeps going only while CarPlay is connected.
    func detachFromScreen() { if !carPlayConnected { pause() } }

    private func tick(_ seconds: Double) {
        guard !tracks.isEmpty, seconds.isFinite else { return }
        time = tracks[trackIndex].start + seconds
        if playing, Date().timeIntervalSince(lastSave) > 15 { saveProgress() }
    }
    private func trackEnded() {
        if trackIndex < tracks.count - 1 { trackIndex += 1; player.replaceCurrentItem(with: AVPlayerItem(url: tracks[trackIndex].url)); player.playImmediately(atRate: rate) }
        else { playing = false; saveProgress(force: true) }
    }

    func saveProgress(force: Bool = false) {
        guard let book, let api, duration > 0, force || Date().timeIntervalSince(lastSave) > 5 else { return }
        lastSave = Date()
        let pct = min(1, time / duration)
        session?.progress(pct)
        struct P: Encodable { let locator: String; let percent: Double; let duration: Double }
        let body = P(locator: String(time), percent: pct, duration: duration)
        Task { _ = try? await api.send("/api/books/\(book.id)/progress", method: "PUT", body: body, as: OK.self) }
        let left = Int((duration - time) / 60)
        LiveActivityManager.shared.update(percent: pct, detail: left >= 60 ? "\(left / 60)h \(left % 60)m left" : "\(left)m left")
    }

    private func updateNowPlaying() {
        guard let book else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: book.title, MPMediaItemPropertyArtist: book.authors, MPMediaItemPropertyPlaybackDuration: duration,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: time, MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0]
        if let a = artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: a.size) { _ in a } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
