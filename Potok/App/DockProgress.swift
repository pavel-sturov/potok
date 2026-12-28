import AppKit

/// A thin progress bar on the Dock icon while something is downloading.
enum DockProgress {
    private static var shown = -1

    static func update(_ torrents: [Torrent]) {
        let active = torrents.filter { [.downloading, .stalled].contains($0.status) && $0.bytesWanted > 0 }
        let wanted = active.reduce(Int64(0)) { $0 + $1.bytesWanted }, done = active.reduce(Int64(0)) { $0 + $1.bytesDone }
        let step = wanted > 0 ? Int(Double(done) / Double(wanted) * 100) : -1
        guard step != shown else { return } // redrawing the Dock tile is not free
        shown = step

        let tile = NSApp.dockTile
        if step < 0 {
            tile.contentView = nil
        } else {
            let view = tile.contentView as? TileView ?? TileView()
            view.progress = Double(step) / 100
            tile.contentView = view
        }
        tile.display()
    }

    private final class TileView: NSView {
        var progress = 0.0

        override func draw(_ dirtyRect: NSRect) {
            NSApp.applicationIconImage.draw(in: bounds)
            let track = NSRect(x: bounds.width * 0.16, y: bounds.height * 0.13, width: bounds.width * 0.68, height: bounds.height * 0.085)
            let radius = track.height / 2
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
            let inner = track.insetBy(dx: 2, dy: 2)
            var fill = inner
            fill.size.width = max(inner.height, inner.width * progress)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: fill, xRadius: fill.height / 2, yRadius: fill.height / 2).fill()
        }
    }
}
