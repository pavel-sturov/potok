import SwiftUI
import UniformTypeIdentifiers

/// Colour carries direction: teal flows in, amber flows out.
enum Theme {
    static let down = Color(light: 0x0B948C, dark: 0x2FD6C8)
    static let up = Color(light: 0xD07A06, dark: 0xFFB43D)
    static let track = Color(nsColor: .quaternaryLabelColor)
    static let bad = Color(light: 0xD23B30, dark: 0xFF6B5E)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        let (l, d) = (make(light), make(dark))
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l })
    }
}

extension UTType {
    static let torrent = UTType(importedAs: "org.bittorrent.torrent", conformingTo: .data)
}

extension LibraryFilter {
    var title: String {
        let resource: LocalizedStringResource = switch self {
        case .all: "All"
        case .downloading: "Downloading"
        case .seeding: "Seeding"
        case .completed: "Completed"
        case .paused: "Paused"
        case .problems: "Problems"
        }
        return AppLanguage.shared.string(resource)
    }
    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .completed: "checkmark.circle"
        case .paused: "pause.circle"
        case .problems: "exclamationmark.triangle"
        }
    }
}

extension SortOrder {
    var title: LocalizedStringKey {
        switch self {
        case .added: "Date Added"
        case .name: "Name"
        case .progress: "Progress"
        case .speed: "Speed"
        case .size: "Size"
        }
    }
}

extension Torrent {
    var tint: Color {
        switch status {
        case .error: Theme.bad
        case .seeding: Theme.up
        case .downloading, .stalled, .metadata, .checking, .moving: Theme.down
        case .queued, .paused, .completed: .secondary
        }
    }
}

/// "↓ 12.4 MB/s" in the colour of its direction.
struct RateLabel: View {
    enum Direction { case down, up }
    let direction: Direction
    let rate: Int

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: direction == .down ? "arrow.down" : "arrow.up")
                .imageScale(.small).fontWeight(.semibold)
                .foregroundStyle(rate > 0 ? AnyShapeStyle(direction == .down ? Theme.down : Theme.up) : AnyShapeStyle(.tertiary))
            Text(Format.rate(rate)).monospacedDigit().foregroundStyle(rate > 0 ? .primary : .tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(direction == .down ? Text("Download speed") : Text("Upload speed"))
        .accessibilityValue(Format.rate(rate))
    }
}
