import CarPlay
import UIKit

/// CarPlay audio app: audiobooks in progress and recently added audiobooks, with the system Now Playing screen.
/// Requires Apple's CarPlay audio entitlement (see README → CarPlay).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        MainActor.assumeIsolated { AudioEngine.shared.carPlayConnected = true }
        let root = CPListTemplate(title: "Folio", sections: [CPListSection(items: [CPListItem(text: "Loading…", detailText: nil)])])
        root.tabImage = UIImage(systemName: "headphones")
        interfaceController.setRootTemplate(root, animated: false, completion: nil)
        Task { @MainActor in await self.reload(root) }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        self.interfaceController = nil
        MainActor.assumeIsolated { AudioEngine.shared.carPlayConnected = false }
    }

    @MainActor private func reload(_ template: CPListTemplate) async {
        guard let s = UserDefaults.standard.string(forKey: "serverURL"), let url = URL(string: s) else {
            template.updateSections([CPListSection(items: [CPListItem(text: "Open Folio on your iPhone to sign in", detailText: nil)])]); return
        }
        let api = APIClient(base: url, token: Keychain.get("token") ?? "")
        let reading: [Book] = (try? await api.send("/api/books?status=reading")) ?? []
        let recent: RecentResponse? = try? await api.send("/api/recent?limit=40")
        let listening = reading.filter { $0.format == "audio" }
        let newAudio = (recent?.items ?? []).filter { $0.isBook && $0.format == "audio" }.prefix(12)

        func item(_ title: String, _ detail: String, cover: String?, open: @escaping () async throws -> Book) -> CPListItem {
            let li = CPListItem(text: title, detailText: detail)
            li.handler = { _, done in
                Task { @MainActor in
                    if let b = try? await open() { await AudioEngine.shared.load(b, api: api, autoplay: true); self.interfaceController?.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil) }
                    done()
                }
            }
            if let cover, !cover.isEmpty { Task { @MainActor in if let img = await ImageCache.shared.image(cover, api: api) { li.setImage(img) } } }
            return li
        }
        var sections: [CPListSection] = []
        if !listening.isEmpty {
            sections.append(CPListSection(items: listening.map { b in item(b.title, "\(Int(b.progress.percent * 100))% · \(b.authors)", cover: b.coverUrl) { b } }, header: "Continue listening", sectionIndexTitle: nil))
        }
        if !newAudio.isEmpty {
            sections.append(CPListSection(items: newAudio.map { e in item(e.title, e.authorLine, cover: e.imagePath) {
                struct Body: Encodable { let sourceId: Int; let entry: Entry }
                return try await api.send("/api/books", method: "POST", body: Body(sourceId: e.sourceId ?? 0, entry: e))
            } }, header: "Recently added", sectionIndexTitle: nil))
        }
        if sections.isEmpty { sections = [CPListSection(items: [CPListItem(text: "No audiobooks yet", detailText: "Add an Audiobookshelf library in Folio")])] }
        template.updateSections(sections)
    }
}
