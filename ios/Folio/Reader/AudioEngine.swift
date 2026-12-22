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
    @Published private(set) var sleepMinutes: Int?
    @Published var rate: Float = UserDefaults.standard.object(forKey: "audioRate") as? Float ?? 1 {
        didSet { UserDefaults.standard.set(rate, forKey: "audioRate"); if playing { player.rate = rate } }
    }
    var api: APIClient?
    var carPlayConnected = false
    private var session: SessionTracker?
    private var sleepTask: Task<Void, Never>?

    private let player = AVPlayer()
    private var tracks: [(url: URL, start: Double, duration: Double)] = []
    private var trackIndex = 0
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var itemStatusObserver: NSKeyValueObservation?
    private var resumeAfterInterruption = false
    private var loadId = 0
    private var lastSave = Date.distantPast
    private var artwork: UIImage?
    var isReady: Bool { book != nil && !tracks.isEmpty }

    private init() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, note.object as? AVPlayerItem === self.player.currentItem else { return }
                self.trackEnded()
            }
        }
        failObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self, note.object as? AVPlayerItem === self.player.currentItem else { return }
                self.handlePlaybackFailure(err)
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optVal = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated { self?.handleInterruption(typeValue: typeVal, optionValue: optVal) }
        }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reasonVal = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw = reasonVal, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, self.playing else { return }
                self.pause()
            }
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

    private func handleInterruption(typeValue: UInt?, optionValue: UInt?) {
        guard let raw = typeValue, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = playing
            if playing { pause() }
        case .ended:
            let shouldResume = optionValue.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            if resumeAfterInterruption && shouldResume { play() }
            resumeAfterInterruption = false
        @unknown default: break
        }
    }

    private func handlePlaybackFailure(_ err: Error?) {
        playing = false
        session?.playing = false
        error = err?.localizedDescription ?? "Audio playback failed."
        LiveActivityManager.shared.update(playing: false, force: true)
        updateNowPlaying()
    }

    private func replaceItem(with url: URL) {
        let item = AVPlayerItem(url: url)
        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let failedId = ObjectIdentifier(observed)
            let err = observed.error
            Task { @MainActor [weak self] in
                guard let self, let cur = self.player.currentItem, ObjectIdentifier(cur) == failedId else { return }
                self.handlePlaybackFailure(err)
            }
        }
        player.replaceCurrentItem(with: item)
    }

    /// Loads a book (no-op if it's already loaded) and optionally starts playing.
    func load(_ book: Book, api: APIClient, autoplay: Bool = false) async {
        if self.book?.id == book.id && !tracks.isEmpty { if autoplay { play() }; return }
        loadId += 1
        let myLoad = loadId
        saveProgress()
        session?.stop(); session = nil
        player.pause(); itemStatusObserver = nil; player.replaceCurrentItem(with: nil)
        playing = false
        self.api = api; self.book = book; loading = true; error = nil; time = 0; duration = 0; tracks = []; trackIndex = 0
        do {
            let loadedTracks: [(url: URL, start: Double, duration: Double)]
            if book.fromAudiobookshelf {
                let r: TracksResponse = try await api.send("/api/books/\(book.id)/tracks")
                loadedTracks = r.tracks.map { t in
                    let tok = api.isLocal || api.token.isEmpty ? "" : (t.url.contains("?") ? "&" : "?") + "token=\(queryEncode(api.token))"
                    return (api.url(t.url + tok), t.startOffset, t.duration)
                }
            } else {
                let file = try await api.download(book) { _ in }
                let d = try await AVURLAsset(url: file).load(.duration).seconds
                loadedTracks = [(file, 0, d.isFinite ? d : 0)]
            }
            guard loadId == myLoad, !Task.isCancelled else { return }
            guard !loadedTracks.isEmpty else { throw APIError.server("No playable audio tracks were found.") }
            tracks = loadedTracks
            duration = tracks.reduce(0) { $0 + $1.duration }
            let start = max(0, (Double(book.progress.locator) ?? 0) - 5)
            setTrack(for: start)
            loading = false
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            let s = SessionTracker(bookId: book.id, mode: "listen", api: api); s.start(); session = s
            if !book.coverUrl.isEmpty {
                let img = await ImageCache.shared.image(book.coverUrl, api: api)
                guard loadId == myLoad else { return }
                artwork = img
            }
            updateNowPlaying()
            if autoplay { play() }
        } catch is CancellationError {
            guard loadId == myLoad else { return }
            loading = false
            if tracks.isEmpty { self.book = nil; self.api = nil }
        } catch {
            guard loadId == myLoad else { return }
            self.error = error.localizedDescription
            loading = false
        }
    }

    private func setTrack(for global: Double) {
        guard !tracks.isEmpty else { return }
        let i = tracks.lastIndex { $0.start <= global } ?? 0
        if i != trackIndex || player.currentItem == nil {
            trackIndex = i
            replaceItem(with: tracks[i].url)
        }
        player.seek(to: CMTime(seconds: max(0, global - tracks[i].start), preferredTimescale: 600))
        time = global
    }

    func play() {
        guard book != nil, !tracks.isEmpty else { return }
        error = nil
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

    func setSleep(_ minutes: Int?) {
        sleepTask?.cancel(); sleepTask = nil; sleepMinutes = minutes
        guard let minutes else { return }
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            self.pause(); self.sleepMinutes = nil
        }
    }

    /// Stops playback, saves progress, and clears the active audiobook (used on mini-player close and mode switches).
    func reset() {
        loadId += 1
        sleepTask?.cancel(); sleepTask = nil; sleepMinutes = nil
        saveProgress(force: true)
        player.pause()
        itemStatusObserver = nil
        player.replaceCurrentItem(with: nil)
        session?.stop(); session = nil
        playing = false; loading = false; error = nil
        book = nil; api = nil; tracks = []; trackIndex = 0; time = 0; duration = 0; artwork = nil
        resumeAfterInterruption = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        LiveActivityManager.shared.end()
    }

    private func tick(_ seconds: Double) {
        guard tracks.indices.contains(trackIndex), seconds.isFinite else { return }
        time = tracks[trackIndex].start + seconds
        if playing, Date().timeIntervalSince(lastSave) > 15 { saveProgress() }
    }
    private func trackEnded() {
        if trackIndex < tracks.count - 1 {
            trackIndex += 1
            replaceItem(with: tracks[trackIndex].url)
            player.playImmediately(atRate: rate)
        } else {
            playing = false; session?.playing = false; time = duration
            saveProgress(force: true)
            LiveActivityManager.shared.update(percent: 1, playing: false, force: true)
            updateNowPlaying()
        }
    }

    func saveProgress(force: Bool = false) {
        guard let book, let api, duration > 0, force || Date().timeIntervalSince(lastSave) > 5 else { return }
        lastSave = Date()
        let pct = min(1, time / duration)
        session?.progress(pct)
        struct P: Encodable { let locator: String; let percent: Double; let duration: Double }
        let body = P(locator: String(time), percent: pct, duration: duration)
        Task { _ = try? await api.send("/api/books/\(book.id)/progress", method: "PUT", body: body, as: OK.self) }
        let left = Int(max(0, duration - time) / 60)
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
