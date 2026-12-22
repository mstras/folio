import SwiftUI

/// Image loader that sends the Folio auth token (AsyncImage can't set headers).
@MainActor final class ImageCache {
    static let shared = ImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 150
        c.totalCostLimit = 120 * 1024 * 1024
        return c
    }()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var generation = 0
    func cached(_ path: String) -> UIImage? { cache.object(forKey: path as NSString) }
    func image(_ path: String, api: APIClient) async -> UIImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        if let t = inflight[path] { return await t.value }
        let gen = generation
        let t = Task<UIImage?, Never> {
            guard let data = try? await api.data(path), let img = UIImage(data: data) else { return nil }
            return await img.byPreparingForDisplay() ?? img
        }
        inflight[path] = t
        let img = await t.value
        guard generation == gen else { return nil }
        inflight[path] = nil
        if let img {
            let cost = max(1, Int(img.size.width * img.size.height * img.scale * img.scale * 4))
            cache.setObject(img, forKey: path as NSString, cost: cost)
        }
        return img
    }
    func clear() {
        generation += 1
        for t in inflight.values { t.cancel() }
        inflight.removeAll()
        cache.removeAllObjects()
    }
}

struct CoverView: View {
    @Environment(AppModel.self) private var model
    let path: String?
    let title: String
    var author: String = ""
    var percent: Double? = nil
    var finished: Bool = false
    var badge: String? = nil
    var format: String? = nil
    @State private var image: UIImage?

    private static let palettes: [(Color, Color)] = [(.init(hex: 0x2b4c5e), .init(hex: 0x16262f)), (.init(hex: 0x6b2d2d), .init(hex: 0x2b1313)), (.init(hex: 0x3d5a3c), .init(hex: 0x18251a)), (.init(hex: 0x5a4a2b), .init(hex: 0x2a2111)), (.init(hex: 0x40345e), .init(hex: 0x1a1527)), (.init(hex: 0x2e5a57), .init(hex: 0x112624))]

    var body: some View {
        let pal = Self.palettes[title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff } % Self.palettes.count]
        ZStack {
            LinearGradient(colors: [pal.0, pal.1], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity)
            } else {
                VStack(alignment: .leading) {
                    Text(title).font(Theme.display(15)).foregroundStyle(Color(hex: 0xfff8ec)).lineLimit(5)
                    Rectangle().fill(Color(hex: 0xfff8ec).opacity(0.6)).frame(width: 24, height: 2).padding(.top, 4)
                    Spacer()
                    Text(author).font(.caption2).foregroundStyle(Color(hex: 0xfff8ec).opacity(0.8)).lineLimit(2)
                }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            // Spine shading
            LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .white.opacity(0.12), location: 0.025), .init(color: .black.opacity(0.06), location: 0.05), .init(color: .clear, location: 0.09)], startPoint: .leading, endPoint: .trailing)
        }
        .aspectRatio(2/3, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            if let badge { Text(badge).font(.system(size: 10, weight: .bold)).kerning(0.6).padding(.horizontal, 6).padding(.vertical, 3).background(Theme.accent, in: RoundedRectangle(cornerRadius: 5)).foregroundStyle(.black).padding(7) }
        }
        .overlay(alignment: .topTrailing) {
            if finished { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.white, .green).padding(6) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let f = format, f != "epub", !f.isEmpty { Text(f == "audio" ? "AUDIO" : f.uppercased()).font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white).padding(6) }
        }
        .overlay(alignment: .bottom) {
            if let p = percent, p > 0, !finished {
                GeometryReader { g in ZStack(alignment: .leading) { Rectangle().fill(.black.opacity(0.4)); Rectangle().fill(Theme.accent).frame(width: g.size.width * p) } }.frame(height: 3)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 5, bottomTrailingRadius: 9, topTrailingRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 8)
        .task(id: path) {
            guard let path, !path.isEmpty, let api = model.api else { image = nil; return }
            if let hit = ImageCache.shared.cached(path) { image = hit; return }
            image = nil
            let img = await ImageCache.shared.image(path, api: api)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { image = img }
        }
    }
}

extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255) }
}

struct BookTile: View {
    let entry: Entry
    var showNew = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverView(path: entry.imagePath, title: entry.title, author: entry.authorLine, percent: entry.percent, finished: entry.finished ?? false, badge: showNew && entry.isNew ? "NEW" : nil, format: entry.format)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(entry.authorLine.isEmpty ? (entry.sourceName ?? "") : entry.authorLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }
}
