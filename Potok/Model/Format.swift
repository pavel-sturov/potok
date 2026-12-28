import Foundation

nonisolated enum Format {
    static func bytes(_ n: Int64) -> String { n.formatted(.byteCount(style: .file, spellsOutZero: false)) }
    static func bytes(_ n: Int) -> String { bytes(Int64(n)) }

    /// Piece sizes are powers of two: 256 kB, not 262.
    static func binary(_ n: Int) -> String { Int64(n).formatted(.byteCount(style: .memory)) }

    /// Whole kilobytes at the least: a flickering "312 bytes/s" is noise.
    static func rate(_ n: Int) -> String {
        guard n >= 1000 else { return String(localized: "0 kB/s") }
        return String(localized: "\(bytes(n))/s")
    }

    static func percent(_ p: Double) -> String {
        // Never round up to 100% while something is still missing.
        let shown = p < 1 ? min((p * 1000).rounded(.down) / 1000, 0.999) : 1
        let digits = shown > 0 && shown < 1 ? 1 : 0
        return shown.formatted(.percent.precision(.fractionLength(digits)))
    }

    static func duration(_ d: Duration) -> String {
        d.formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }

    static func ratio(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(2))) }
}
