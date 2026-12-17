import Foundation

/// A small DOM built with XMLParser. Element and attribute names have their namespace prefixes removed,
/// matching the server's `removeNSPrefix` parsing, so `dc:creator` is `creator`.
final class XNode {
    let name: String
    let attrs: [String: String]
    var children: [XNode] = []
    var text = ""

    init(name: String, attrs: [String: String]) { self.name = name; self.attrs = attrs }

    subscript(attr: String) -> String? { attrs[attr] }
    func child(_ n: String) -> XNode? { children.first { $0.name == n } }
    func all(_ n: String) -> [XNode] { children.filter { $0.name == n } }
    /// Own text plus the text of all descendants (for XHTML content).
    var deepText: String { children.isEmpty ? text : text + children.map(\.deepText).joined() }
    /// Trimmed text of a child element, or "".
    func text(of n: String) -> String { child(n)?.deepText.trimmed ?? "" }

    static func parse(_ data: Data) -> XNode? {
        let b = Builder()
        let p = XMLParser(data: sanitize(data))
        p.shouldProcessNamespaces = false
        p.shouldResolveExternalEntities = false
        p.delegate = b
        _ = p.parse()
        return b.root
    }
    static func parse(_ s: String) -> XNode? { parse(Data(s.utf8)) }

    /// XMLParser stops at HTML-only named entities (&nbsp; and friends), which catalogs often emit.
    /// Rewrite them as numeric references first.
    static func sanitize(_ data: Data) -> Data {
        guard data.contains(0x26) else { return data } // "&"
        let s = String(decoding: data, as: UTF8.self)
        let fixed = s.reReplace("&([A-Za-z][A-Za-z0-9]*);") { g in
            switch g[1] {
            case "amp", "lt", "gt", "quot", "apos": return g[0]
            default:
                if let v = htmlEntityCodes[g[1]] { return "&#\(v);" }
                return "&amp;\(g[1]);"
            }
        }
        return Data(fixed.utf8)
    }
    private static let htmlEntityCodes: [String: Int] = [
        "nbsp": 160, "iexcl": 161, "copy": 169, "laquo": 171, "reg": 174, "deg": 176, "middot": 183, "raquo": 187, "frac12": 189,
        "eacute": 233, "egrave": 232, "aacute": 225, "agrave": 224, "oacute": 243, "uacute": 250, "iacute": 237, "ntilde": 241, "uuml": 252, "ouml": 246, "auml": 228, "ccedil": 231, "szlig": 223,
        "ndash": 8211, "mdash": 8212, "lsquo": 8216, "rsquo": 8217, "sbquo": 8218, "ldquo": 8220, "rdquo": 8221, "bdquo": 8222, "bull": 8226, "hellip": 8230, "trade": 8482, "euro": 8364, "times": 215, "shy": 173,
    ]

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        var stack: [XNode] = []
        static func local(_ n: String) -> String { n.split(separator: ":").last.map(String.init) ?? n }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            var attrs: [String: String] = [:]
            for (k, v) in attributeDict where !k.hasPrefix("xmlns") { attrs[Self.local(k)] = v }
            let n = XNode(name: Self.local(elementName), attrs: attrs)
            if let top = stack.last { top.children.append(n) } else if root == nil { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) { _ = stack.popLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { stack.last?.text += String(decoding: CDATABlock, as: UTF8.self) }
    }
}
