import Foundation

/// Romaji de títulos japoneses (canciones, artistas) con el analizador de texto de iOS:
/// lee el kanji con su lectura japonesa (no la china, como hace la transliteración simple).
enum Romaji {
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()
    private static let particles = ["は": "wa", "を": "o", "へ": "e"]

    static func hasJapanese(_ s: String) -> Bool {
        s.unicodeScalars.contains {
            (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xFF66...0xFF9F).contains($0.value)
        }
    }

    /// El texto en romaji, o el mismo si no lleva japonés.
    static func of(_ s: String) -> String {
        guard hasJapanese(s) else { return s }
        lock.lock()
        if let c = cache[s] { lock.unlock(); return c }
        lock.unlock()

        let ns = s as NSString
        let cf = s as CFString
        let tok = CFStringTokenizerCreate(nil, cf, CFRangeMake(0, ns.length), kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        var out = ""
        var last = 0
        while CFStringTokenizerAdvanceToNextToken(tok).rawValue != 0 {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            guard r.location != kCFNotFound else { break }
            if r.location > last { out += ns.substring(with: NSRange(location: last, length: r.location - last)) }
            let piece = ns.substring(with: NSRange(location: r.location, length: r.length))
            if hasJapanese(piece) {
                var word: String
                if let p = particles[piece], !out.isEmpty {
                    word = p
                } else if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tok, kCFStringTokenizerAttributeLatinTranscription) as? String, !latin.isEmpty {
                    word = fold(latin)
                    word = word.prefix(1).uppercased() + word.dropFirst()
                } else {
                    word = piece
                }
                if let c = out.last, !c.isWhitespace, !"(（「『【-~～".contains(c) { out += " " }
                out += word
            } else {
                out += piece
            }
            last = r.location + r.length
        }
        if last < ns.length { out += ns.substring(from: last) }
        out = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if out.isEmpty { out = s }
        lock.lock(); cache[s] = out; lock.unlock()
        return out
    }

    /// Vocales largas con macrón (ō) a dos letras (ou) y sin otros acentos.
    private static func fold(_ s: String) -> String {
        var t = s
        for (a, b) in [("ā", "aa"), ("ī", "ii"), ("ū", "uu"), ("ē", "ee"), ("ō", "ou"), ("Ā", "Aa"), ("Ī", "Ii"), ("Ū", "Uu"), ("Ē", "Ee"), ("Ō", "Ou")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.folding(options: .diacriticInsensitive, locale: nil)
    }
}

extension String {
    /// Romaji si lleva japonés; si no, el mismo texto.
    var romaji: String { Romaji.of(self) }
}
