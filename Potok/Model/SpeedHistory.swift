import Foundation

/// The last two minutes of transfer rates, one sample per tick.
nonisolated struct SpeedHistory: Equatable {
    static let capacity = 120
    private(set) var down: [Double] = []
    private(set) var up: [Double] = []

    var isIdle: Bool { !down.contains { $0 > 0 } && !up.contains { $0 > 0 } }
    var peak: Double { max(down.max() ?? 0, up.max() ?? 0) }

    mutating func append(down d: Int, up u: Int) {
        down.append(Double(d))
        up.append(Double(u))
        if down.count > Self.capacity {
            down.removeFirst(down.count - Self.capacity)
            up.removeFirst(up.count - Self.capacity)
        }
    }
}
