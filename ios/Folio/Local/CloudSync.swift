import Foundation

/// iCloud sync for standalone mode.
///
/// Each device writes its full copy of the reading data to `Sync/<device-id>.json` in the app's iCloud
/// container and merges every other device's file into its own. Because records merge last-writer-wins
/// with tombstones (see `LState.merge`), devices never conflict over a shared file and the order of
/// merges doesn't matter. Library passwords and AI keys are not in these files; they sync through
/// iCloud Keychain instead.
final class CloudSync: @unchecked Sendable {
    static let containerId = "iCloud.com.strasserco.folio"
    static let modeKey = "syncMode" // "off" | "icloud"
    static let lastSyncKey = "lastCloudSync"

    private let queue = DispatchQueue(label: "folio.cloudsync", qos: .utility)
    let deviceId: String
    private let forceEnabled: Bool?

    /// `enabled` lets tests turn sync on without touching UserDefaults.
    init(enabled: Bool? = nil) {
        forceEnabled = enabled
        if let id = UserDefaults.standard.string(forKey: "deviceId") { deviceId = id }
        else { let id = UUID().uuidString.lowercased(); UserDefaults.standard.set(id, forKey: "deviceId"); deviceId = id }
    }

    var enabled: Bool { forceEnabled ?? (UserDefaults.standard.string(forKey: Self.modeKey) == "icloud") }

    static var signedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }
    static var lastSync: Date? { UserDefaults.standard.object(forKey: lastSyncKey) as? Date }

    /// Blocking: the first call can take a moment while iCloud sets the container up. Never call on the main thread.
    private func syncDir() -> URL? {
        guard let c = FileManager.default.url(forUbiquityContainerIdentifier: Self.containerId) else { return nil }
        let d = c.appendingPathComponent("Documents", isDirectory: true).appendingPathComponent("Sync", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func readOthers() async -> [LState] {
        await withCheckedContinuation { c in queue.async { c.resume(returning: self.readOthersNow()) } }
    }

    func write(_ state: LState) async {
        guard let data = try? JSONEncoder().encode(state) else { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                defer { c.resume() }
                guard let dir = self.syncDir() else { return }
                let url = dir.appendingPathComponent("\(self.deviceId).json")
                var err: NSError?
                NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
                    try? data.write(to: u, options: .atomic)
                }
                if err == nil { UserDefaults.standard.set(Date(), forKey: Self.lastSyncKey) }
            }
        }
    }

    private func readOthersNow() -> [LState] {
        guard let dir = syncDir() else { return [] }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        var out: [LState] = []
        for name in names {
            // Files not downloaded yet appear as ".<name>.icloud" placeholders: ask for them, read them next time.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(".icloud".count))
                try? fm.startDownloadingUbiquitousItem(at: dir.appendingPathComponent(real))
                continue
            }
            guard name.hasSuffix(".json"), name != "\(deviceId).json" else { continue }
            let url = dir.appendingPathComponent(name)
            var err: NSError?
            var data: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in data = try? Data(contentsOf: u) }
            if let data, let s = try? JSONDecoder().decode(LState.self, from: data) { out.append(s) }
        }
        UserDefaults.standard.set(Date(), forKey: Self.lastSyncKey)
        return out
    }
}
