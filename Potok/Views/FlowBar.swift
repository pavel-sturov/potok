import SwiftUI

/// A progress bar that shows which stretches of the torrent are already here,
/// not just how many. Pieces arrive out of order, and you can watch the gaps close.
struct FlowBar: View {
    let map: Data
    let progress: Double
    let isUniform: Bool
    let tint: Color

    var body: some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            let full = CGRect(origin: .zero, size: size)
            ctx.clip(to: Path(roundedRect: full, cornerRadius: size.height / 2))
            ctx.fill(Path(full), with: .color(Theme.track))
            if isUniform {
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width * progress, height: size.height)), with: .color(tint))
                return
            }
            // Merge equal neighbours: a mostly finished bar is a handful of rectangles.
            let n = map.count
            guard n > 0 else { return }
            let w = size.width / CGFloat(n)
            map.withUnsafeBytes { bytes in
                var i = 0
                while i < n {
                    let v = bytes[i]
                    var j = i + 1
                    while j < n, bytes[j] == v { j += 1 }
                    if v > 0 {
                        let rect = CGRect(x: CGFloat(i) * w, y: 0, width: CGFloat(j - i) * w + 0.25, height: size.height)
                        ctx.fill(Path(rect), with: .color(tint.opacity(0.25 + 0.75 * Double(v) / 255)))
                    }
                    i = j
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Format.percent(progress))
    }
}

/// Every piece as a cell. Cells light up as data lands.
struct PieceGrid: View {
    let cells: Data

    static let maxCells = 700
    private let side: CGFloat = 7, gap: CGFloat = 2

    var body: some View {
        GeometryReader { geo in
            Canvas(rendersAsynchronously: true) { ctx, size in
                let columns = Self.columns(size.width, side + gap, gap)
                guard columns > 0 else { return }
                let step = (size.width + gap) / CGFloat(columns)
                for (i, cell) in cells.enumerated() {
                    let rect = CGRect(x: CGFloat(i % columns) * step, y: CGFloat(i / columns) * (side + gap), width: step - gap, height: side)
                    let shape = Path(roundedRect: rect, cornerRadius: 1.8)
                    let fill = Double(cell & 63) / 63
                    // One fill per cell: merged into a single path, RenderBox leaves specks between rows.
                    switch cell >> 6 {
                    case 3: ctx.fill(shape, with: .color(Theme.down))
                    case 2: ctx.fill(shape, with: .color(Theme.up))
                    case _ where fill > 0: ctx.fill(shape, with: .color(Theme.down.opacity(0.2 + 0.6 * fill)))
                    case 1: ctx.fill(shape, with: .color(Theme.track))
                    default: ctx.stroke(Path(roundedRect: rect.insetBy(dx: 0.4, dy: 0.4), cornerRadius: 1.8), with: .color(Theme.track), lineWidth: 0.8)
                    }
                }
            }
            .preference(key: HeightKey.self, value: Self.height(cells.count, width: geo.size.width, side: side, gap: gap))
        }
        .modifier(SelfSizing())
        .accessibilityHidden(true)
    }

    private static func columns(_ width: CGFloat, _ pitch: CGFloat, _ gap: CGFloat) -> Int { max(0, Int((width + gap) / pitch)) }

    private static func height(_ count: Int, width: CGFloat, side: CGFloat, gap: CGFloat) -> CGFloat {
        let c = columns(width, side + gap, gap)
        guard c > 0, count > 0 else { return 0 }
        return CGFloat((count + c - 1) / c) * (side + gap) - gap
    }

    private struct HeightKey: PreferenceKey {
        static var defaultValue: CGFloat { 0 }
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private struct SelfSizing: ViewModifier {
        @State private var height: CGFloat = 0
        func body(content: Content) -> some View {
            content.frame(height: height).onPreferenceChange(HeightKey.self) { height = $0 }
        }
    }
}

/// Download above the waterline, upload mirrored below it.
/// Shapes rather than a Canvas, so the main thread never rasterises it.
struct SpeedGraph: View {
    let history: SpeedHistory

    var body: some View {
        let hasUpload = history.up.contains { $0 > 0 }
        let peakDown = max(history.down.max() ?? 0, 1), peakUp = max(history.up.max() ?? 0, 1)
        // One scale for both, unless upload would vanish next to a fast download.
        let scale = max(peakDown, peakUp * 0.5)
        VStack(spacing: 0) {
            Trace(samples: history.down, scale: scale, color: Theme.down)
            Rectangle().fill(Theme.track).frame(height: 0.5)
            if hasUpload {
                Trace(samples: history.up, scale: max(peakUp, scale * 0.25), color: Theme.up)
                    .scaleEffect(y: -1).frame(height: 14)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Trace: View {
        let samples: [Double], scale: Double, color: Color

        var body: some View {
            if samples.contains(where: { $0 > 0 }) {
                ZStack {
                    Curve(samples: samples, scale: scale, closed: true)
                        .fill(LinearGradient(colors: [color.opacity(0.34), color.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                    Curve(samples: samples, scale: scale, closed: false)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            } else {
                Color.clear
            }
        }
    }

    private struct Curve: Shape {
        let samples: [Double], scale: Double, closed: Bool

        nonisolated func path(in rect: CGRect) -> Path {
            guard samples.count > 1 else { return Path() }
            let step = rect.width / CGFloat(SpeedHistory.capacity - 1)
            let start = rect.maxX - CGFloat(samples.count - 1) * step
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: start + CGFloat(i) * step, y: rect.maxY - (rect.height - 2) * CGFloat(min(samples[i] / scale, 1)))
            }
            // Samples steer the curve and it passes through the midpoints: smooth, and never overshoots.
            var path = Path()
            path.move(to: point(0))
            for i in 1..<samples.count - 1 {
                let here = point(i), next = point(i + 1)
                path.addQuadCurve(to: CGPoint(x: (here.x + next.x) / 2, y: (here.y + next.y) / 2), control: here)
            }
            let last = point(samples.count - 1)
            path.addLine(to: last)
            if closed {
                path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
                path.addLine(to: CGPoint(x: start, y: rect.maxY))
                path.closeSubpath()
            }
            return path
        }
    }
}
