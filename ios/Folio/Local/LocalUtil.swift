import Foundation
import CryptoKit

/// Error raised by the on-device backend. Mirrors the server's `{ error }` responses.
struct LocalError: LocalizedError {
    let message: String
    let status: Int
    init(_ status: Int, _ message: String) { self.status = status; self.message = message }
    var errorDescription: String? { message }
}

enum Clock {
    static var nowMs: Double { (Date().timeIntervalSince1970 * 1000).rounded() }
}

// MARK: - Regex helpers (NSRegularExpression keeps the patterns identical to the server's JavaScript)

private let reCache = NSCache<NSString, NSRegularExpression>()

func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
    let key = "\(options.rawValue)|\(pattern)" as NSString
    if let r = reCache.object(forKey: key) { return r }
    let r = try! NSRegularExpression(pattern: pattern, options: options)
    reCache.setObject(r, forKey: key)
    return r
}

extension String {
    var ns: NSString { self as NSString }
    var fullRange: NSRange { NSRange(location: 0, length: utf16.count) }

    func reReplace(_ pattern: String, _ template: String, _ options: NSRegularExpression.Options = []) -> String {
        regex(pattern, options).stringByReplacingMatches(in: self, range: fullRange, withTemplate: template)
    }
    /// Capture groups of the first match (index 0 is the whole match); nil when no match. Missing groups are "".
    func reMatch(_ pattern: String, _ options: NSRegularExpression.Options = []) -> [String]? {
        guard let m = regex(pattern, options).firstMatch(in: self, range: fullRange) else { return nil }
        return (0..<m.numberOfRanges).map { i in let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
    }
    func reTest(_ pattern: String, _ options: NSRegularExpression.Options = []) -> Bool {
        regex(pattern, options).firstMatch(in: self, range: fullRange) != nil
    }
    func reAll(_ pattern: String, _ options: NSRegularExpression.Options = []) -> [[String]] {
        regex(pattern, options).matches(in: self, range: fullRange).map { m in
            (0..<m.numberOfRanges).map { i in let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
        }
    }
    /// Replace each match with the result of `transform(groups)`.
    func reReplace(_ pattern: String, _ options: NSRegularExpression.Options = [], transform: ([String]) -> String) -> String {
        let matches = regex(pattern, options).matches(in: self, range: fullRange)
        if matches.isEmpty { return self }
        let out = NSMutableString(string: self)
        for m in matches.reversed() {
            let groups = (0..<m.numberOfRanges).map { i in let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
            out.replaceCharacters(in: m.range, with: transform(groups))
        }
        return out as String
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private let namedEntities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "mdash": "—", "ndash": "–", "hellip": "…"]

func decodeEntities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    return s.reReplace("&(#x?[0-9a-f]+|[a-z]+);", .caseInsensitive) { g in
        let e = g[1]
        if e.hasPrefix("#") {
            let hex = e.dropFirst().lowercased().hasPrefix("x")
            let n = hex ? UInt32(e.dropFirst(2), radix: 16) : UInt32(e.dropFirst())
            if let n, let u = Unicode.Scalar(n) { return String(Character(u)) }
            return g[0]
        }
        return namedEntities[e.lowercased()] ?? g[0]
    }
}

func stripHtml(_ s: String) -> String {
    let t = s.reReplace("<(script|style)[\\s\\S]*?</\\1>", "", .caseInsensitive)
        .reReplace("<br\\s*/?>", "\n", .caseInsensitive)
        .reReplace("</(p|div|li|h\\d)>", "\n", .caseInsensitive)
        .reReplace("<[^>]+>", "")
    return decodeEntities(t).reReplace("[ \\t]+", " ").reReplace("\\n\\s*\\n\\s*", "\n\n").trimmed
}

func sha1Hex(_ s: String) -> String {
    Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Resolve `href` against `base` the way `new URL(href, base)` does in JavaScript.
func resolveURL(_ href: String?, base: String) -> String {
    guard let href = href?.trimmed, !href.isEmpty else { return "" }
    let b = URL(string: base)
    if let u = URL(string: href, relativeTo: b) { return u.absoluteString }
    if let enc = href.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlPathAllowed).union(.urlQueryAllowed)),
       let u = URL(string: enc, relativeTo: b) { return u.absoluteString }
    return href
}

func queryEncode(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

/// Normalizes a library URL for comparison (lowercases scheme/host and trims trailing slashes).
func normalizeLibraryURL(_ raw: String) -> String {
    let trimmed = raw.trimmed
    guard var comps = URLComponents(string: trimmed) else { return trimmed.reReplace("/+$", "").lowercased() }
    comps.scheme = comps.scheme?.lowercased()
    comps.host = comps.host?.lowercased()
    while comps.path.hasSuffix("/") && comps.path.count > 1 { comps.path.removeLast() }
    if comps.path == "/" { comps.path = "" }
    return (comps.string ?? trimmed).reReplace("/+$", "")
}

private enum ISOFormatters {
    static let lock = NSLock()
    static let frac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static let std = ISO8601DateFormatter()
    static let date: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f }()
}

/// ISO-8601 parse that accepts fractional seconds and plain dates; returns epoch ms or 0.
func parseDateMs(_ s: String?) -> Double {
    guard let s, !s.isEmpty else { return 0 }
    ISOFormatters.lock.lock()
    defer { ISOFormatters.lock.unlock() }
    if let d = ISOFormatters.frac.date(from: s) ?? ISOFormatters.std.date(from: s) ?? ISOFormatters.date.date(from: s) {
        return d.timeIntervalSince1970 * 1000
    }
    return 0
}

func isoString(ms: Double) -> String {
    ISOFormatters.lock.lock()
    defer { ISOFormatters.lock.unlock() }
    return ISOFormatters.frac.string(from: Date(timeIntervalSince1970: ms / 1000))
}

// MARK: - JSON helpers for loosely typed bodies (OPDS 2, Audiobookshelf, AI providers)

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String { if let s = self[k] as? String { return s }; if let n = self[k] as? NSNumber { return n.stringValue }; return "" }
    func num(_ k: String) -> Double { if let n = self[k] as? NSNumber { return n.doubleValue }; if let s = self[k] as? String { return Double(s) ?? 0 }; return 0 }
    func obj(_ k: String) -> JSON { self[k] as? JSON ?? [:] }
    func list(_ k: String) -> [JSON] { if let a = self[k] as? [JSON] { return a }; if let o = self[k] as? JSON { return [o] }; return [] }
    func has(_ k: String) -> Bool { self[k] != nil && !(self[k] is NSNull) }
}

func jsonObject(_ data: Data) throws -> Any { try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
func jsonData(_ obj: Any) -> Data { (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8) }

/// Natural ordering for file names ("page2" before "page10").
func naturalLess(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
