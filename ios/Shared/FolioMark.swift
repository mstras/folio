import SwiftUI

/// Folio's brand palette: solid amber shades, deeper in light mode so the mark holds up on cream.
enum Brand {
    private static func dyn(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
    static let main = dyn(0xeaa53c, 0xd59536)
    static let mid = dyn(0xc38830, 0xb27b2b)
    static let deep = dyn(0xa06e25, 0x8e6120)
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}

/// The Folio mark: book spines on a shelf, the newest leaning in. Drawn natively so it scales crisply.
struct FolioMark: View {
    var body: some View {
        Canvas { ctx, size in
            // Artwork lives in a 512-unit square; this frame centres it with even padding.
            let side: CGFloat = 470, ox: CGFloat = 60.6, oy: CGFloat = 37.9
            let s = min(size.width, size.height) / side
            ctx.translateBy(x: (size.width - side * s) / 2, y: (size.height - side * s) / 2)
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: -ox, y: -oy)
            func spine(_ r: CGRect, _ c: Color, radius: CGFloat = 14) { ctx.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(c)) }
            spine(CGRect(x: 96, y: 150, width: 70, height: 262), Brand.deep)
            spine(CGRect(x: 186, y: 110, width: 70, height: 302), Brand.mid)
            spine(CGRect(x: 276, y: 176, width: 70, height: 236), Brand.main)
            var lean = ctx
            lean.translateBy(x: 436, y: 412); lean.rotate(by: .degrees(14)); lean.translateBy(x: -436, y: -412)
            lean.fill(Path(roundedRect: CGRect(x: 366, y: 118, width: 70, height: 300), cornerRadius: 14), with: .color(Brand.main))
            spine(CGRect(x: 84, y: 424, width: 360, height: 12), Brand.deep, radius: 6)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Folio")
    }
}

/// Loading indicator in the brand's language: three spines rising and settling.
struct ShelfLoader: View {
    var size: CGFloat = 28
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.12) {
            bar(Brand.deep, phase ? 0.9 : 0.5)
            bar(Brand.mid, phase ? 0.55 : 0.9)
            bar(Brand.main, phase ? 0.85 : 0.7)
        }
        .frame(width: size, height: size, alignment: .bottom)
        .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { phase = true } } }
        .accessibilityLabel("Loading")
    }
    private func bar(_ c: Color, _ h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.06).fill(c).frame(width: size * 0.24, height: size * h)
    }
}
