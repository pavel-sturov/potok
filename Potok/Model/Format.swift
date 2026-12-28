import Foundation

enum Format {
    private static var locale: Locale { AppLanguage.shared.locale }

    static func date(_ timestamp: TimeInterval) -> String {
        Date(timeIntervalSince1970: timestamp).formatted(.dateTime.locale(locale).day().month(.abbreviated).year().hour().minute())
    }

    static func bytes(_ n: Int64) -> String { n.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)) }
    static func bytes(_ n: Int) -> String { bytes(Int64(n)) }

    /// Piece sizes are powers of two: 256 kB, not 262.
    static func binary(_ n: Int) -> String { Int64(n).formatted(.byteCount(style: .memory).locale(locale)) }

    /// Whole kilobytes at the least: a flickering "312 bytes/s" is noise.
    static func rate(_ n: Int) -> String {
        guard n >= 1000 else { return AppLanguage.shared.string("0 kB/s") }
        return AppLanguage.shared.string("\(bytes(n))/s")
    }

    static func percent(_ p: Double) -> String {
        // Never round up to 100% while something is still missing.
        let shown = p < 1 ? min((p * 1000).rounded(.down) / 1000, 0.999) : 1
        let digits = shown > 0 && shown < 1 ? 1 : 0
        return shown.formatted(.percent.precision(.fractionLength(digits)).locale(locale))
    }

    static func duration(_ d: Duration) -> String {
        d.formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2).locale(locale))
    }

    static func ratio(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(2)).locale(locale)) }
}
