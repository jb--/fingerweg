import AppKit

/// Debug window: mirrored camera image with what the detector sees drawn on top.
/// It floats above the blackout so you can tune while the screen is black.
@MainActor
final class Monitor: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let view = MonitorView()
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Fingerweg – Monitor"
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Blackout.level.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = view
        window.delegate = self
        window.center()
        return window
    }()

    var isOpen: Bool { window.isVisible }

    func show() {
        window.orderFrontRegardless()
        window.makeKey()
    }

    func update(_ sighting: Sighting, analysis: Analysis, status: String) {
        view.sighting = sighting
        view.analysis = analysis
        view.status = status
        view.needsDisplay = true
    }

    func updateStatus(_ status: String) {
        guard view.status != status else { return }
        view.status = status
        view.needsDisplay = true
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

final class MonitorView: NSView {
    var sighting: Sighting?
    var analysis = Analysis()
    var status = ""

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        guard let sighting, let image = sighting.image else {
            text("Warte auf Kamera …", at: CGPoint(x: 16, y: bounds.midY), color: .gray)
            return
        }

        let imageSize = CGSize(width: image.width, height: image.height)
        let scale = min(bounds.width / imageSize.width, (bounds.height - 56) / imageSize.height)
        let frame = CGRect(x: (bounds.width - imageSize.width * scale) / 2,
                           y: 56 + (bounds.height - 56 - imageSize.height * scale) / 2,
                           width: imageSize.width * scale, height: imageSize.height * scale)

        // Mirror horizontally, like a mirror. Vision's normalized coordinates
        // share the image's bottom-left origin, so overlays map straight onto it.
        ctx.saveGState()
        ctx.translateBy(x: frame.midX, y: 0)
        ctx.scaleBy(x: -1, y: 1)
        ctx.translateBy(x: -frame.midX, y: 0)
        ctx.draw(image, in: frame)

        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: frame.minX + p.x * frame.width, y: frame.minY + p.y * frame.height)
        }
        func map(_ r: CGRect) -> CGRect {
            CGRect(origin: map(r.origin), size: CGSize(width: r.width * frame.width, height: r.height * frame.height))
        }
        func dot(_ p: CGPoint, _ color: NSColor, radius: CGFloat = 3) {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)).fill()
        }

        for face in sighting.faces {
            NSColor.white.withAlphaComponent(0.6).setStroke()
            let path = NSBezierPath(rect: map(face))
            path.lineWidth = 1
            path.stroke()
        }
        for zone in analysis.heads + analysis.mouths {
            (analysis.touching ? NSColor.systemRed : NSColor.systemGreen).setStroke()
            let path = NSBezierPath(rect: map(zone))
            path.lineWidth = 3
            path.stroke()
        }

        let bones: [(Sighting.Joint, Sighting.Joint)] = [
            (.leftShoulder, .rightShoulder), (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
            (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist), (.neck, .nose),
        ]
        NSColor.systemTeal.setStroke()
        for body in sighting.bodies {
            for (a, b) in bones {
                guard let pa = body[a], let pb = body[b] else { continue }
                let path = NSBezierPath()
                path.move(to: map(pa))
                path.line(to: map(pb))
                path.lineWidth = 2
                path.stroke()
            }
            for point in body.values { dot(map(point), .systemTeal, radius: 4) }
        }
        for hand in sighting.hands {
            for point in hand { dot(map(point), .systemYellow) }
        }
        for point in analysis.hits { dot(map(point), .systemRed, radius: 7) }
        ctx.restoreGState()

        let face = "Gesichter: \(sighting.faces.count)"
        let body = "Körper: \(sighting.bodies.count)"
        let hands = "Hände: \(sighting.hands.count)"
        let verdict = analysis.reason.map { "● \($0)" } ?? "○ frei"
        text("\(face)    \(body)    \(hands)    \(verdict)", at: CGPoint(x: 16, y: 30),
             color: analysis.touching ? .systemRed : .white)
        text(status, at: CGPoint(x: 16, y: 10), color: .gray)
    }

    private func text(_ string: String, at point: CGPoint, color: NSColor) {
        (string as NSString).draw(at: point, withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color,
        ])
    }
}
