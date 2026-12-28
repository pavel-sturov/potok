import Foundation

/// Something the user pasted or dropped that leads to a torrent.
nonisolated enum Link: Hashable {
    case magnet(String)
    case torrentURL(URL)
    case torrentFile(URL)

    /// Finds every usable link in free-form text, bare info-hashes included.
    static func parse(_ text: String) -> [Link] {
        var found: [Link] = []
        var seen = Set<Link>()
        for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "\"" || $0 == "<" || $0 == ">" }) {
            guard let link = parseWord(String(word)), seen.insert(link).inserted else { continue }
            found.append(link)
        }
        return found
    }

    private static func parseWord(_ word: String) -> Link? {
        let lower = word.lowercased()
        if lower.hasPrefix("magnet:?") { return lower.contains("xt=urn:bt") ? .magnet(word) : nil }
        if word.wholeMatch(of: /[0-9a-fA-F]{40}|[A-Za-z2-7]{32}/) != nil {
            return .magnet("magnet:?xt=urn:btih:\(word)")
        }
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") { return URL(string: word).map(Link.torrentURL) }
        return nil
    }

    init?(url: URL) {
        if url.isFileURL { self = .torrentFile(url) }
        else if let link = Link.parse(url.absoluteString).first { self = link }
        else { return nil }
    }
}
