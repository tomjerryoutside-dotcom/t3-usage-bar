import AppKit

struct QuotaIcon {
    struct Bar {
        let title: String
        let remaining: Double?
    }

    let bars: [Bar]

    var tooltip: String {
        bars.map { bar in
            let label = bar.remaining.map { $0.formatted(.percent.precision(.fractionLength(1))) + " 剩余" } ?? "暂无额度"
            return "\(bar.title)  \(label)"
        }.joined(separator: "\n")
    }

    func image(menuBarHeight: CGFloat) -> NSImage {
        let trackHeight = (menuBarHeight * 0.8).rounded(.down)
        let size = NSSize(width: 23, height: trackHeight + 2)
        let image = NSImage(size: size, flipped: false) { _ in
            for index in 0..<5 {
                let track = NSRect(x: 1 + 4.5 * CGFloat(index), y: 1, width: 3, height: trackHeight)
                let remaining = bars.indices.contains(index) ? bars[index].remaining : nil
                if let remaining {
                    NSColor.black.withAlphaComponent(0.23).setFill()
                    NSBezierPath(roundedRect: track, xRadius: 1.25, yRadius: 1.25).fill()
                    let height = track.height * remaining
                    if height > 0 {
                        NSColor.black.setFill()
                        let fill = NSRect(x: track.minX, y: track.minY, width: track.width, height: height)
                        NSBezierPath(roundedRect: fill, xRadius: 1.25, yRadius: min(1.25, height / 2)).fill()
                    }
                } else {
                    NSColor.black.withAlphaComponent(0.33).setStroke()
                    let outline = NSBezierPath(roundedRect: track.insetBy(dx: 0.4, dy: 0.4), xRadius: 1, yRadius: 1)
                    outline.lineWidth = 0.8
                    outline.stroke()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "T3 剩余额度，依面板顺序"
        return image
    }
}
