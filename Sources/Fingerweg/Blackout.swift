import AppKit

/// Black windows over every screen, shown while a hand is at the head or,
/// in TV mode, while someone is missing.
@MainActor
final class Blackout {
    static let level = NSWindow.Level.screenSaver
    private var windows: [NSWindow] = []
    private var lastSaying: String?

    var isShown: Bool { !windows.isEmpty }

    /// Covers every screen with the same saying, picked at random from `sayings`,
    /// above a small `footer` line.
    func show(sayings: [String], footer: String) {
        guard windows.isEmpty else { return }
        let saying = sayings.filter { $0 != lastSaying }.randomElement() ?? sayings.first ?? ""
        lastSaying = saying
        windows = NSScreen.screens.map { makeWindow(for: $0, saying: saying, footer: footer) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            for window in windows { window.animator().alphaValue = 1 }
        }
    }

    /// Replaces the footer line, for a countdown.
    func setFooter(_ footer: String) {
        for window in windows {
            (window.contentView as? BlackoutView)?.footer = footer
        }
    }

    func hide() {
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            for window in closing { window.animator().alphaValue = 0 }
        }, completionHandler: {
            for window in closing { window.orderOut(nil) }
        })
    }

    private func makeWindow(for screen: NSScreen, saying: String, footer: String) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = Self.level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .black
        window.alphaValue = 0
        window.hasShadow = false
        window.contentView = BlackoutView(saying: saying, footer: footer)
        window.setFrame(screen.frame, display: false)
        window.orderFrontRegardless()
        return window
    }
}

/// Near-black page with a warm glow behind an editorial quote:
/// small spaced caps on top, the saying in large Didot italic, a hairline and a footer.
private final class BlackoutView: NSView {
    private static let ember = NSColor(red: 1, green: 0.42, blue: 0.24, alpha: 1)

    private let saying: String
    var footer: String {
        didSet { if footer != oldValue { needsDisplay = true } }
    }

    init(saying: String, footer: String) {
        self.saying = saying
        self.footer = footer
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.02, alpha: 1).setFill()
        bounds.fill()

        let glow = NSGradient(colors: [
            NSColor(red: 0.22, green: 0.07, blue: 0.03, alpha: 1),
            NSColor(red: 0.07, green: 0.02, blue: 0.01, alpha: 1),
            NSColor(white: 0.02, alpha: 1),
        ], atLocations: [0, 0.45, 1], colorSpace: .sRGB)
        glow?.draw(in: bounds, relativeCenterPosition: NSPoint(x: 0, y: -0.05))

        let width = min(bounds.width * 0.72, 1100)
        let quoteSize = max(36, min(bounds.width / 22, 76))
        let quote = attributed(saying, font: font("Didot-Italic", quoteSize, fallback: .serif),
                               color: NSColor(white: 0.94, alpha: 1), kern: 0, lineHeight: 1.12)
        let quoteHeight = quote.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin]).height.rounded(.up)

        let label = attributed("F I N G E R W E G", font: font("AvenirNextCondensed-DemiBold", 15),
                               color: Self.ember, kern: 4, lineHeight: 1)
        let tally = attributed(footer,
                               font: font("AvenirNext-Regular", 15),
                               color: NSColor(white: 0.5, alpha: 1), kern: 1.5, lineHeight: 1)

        let gap: CGFloat = 36
        let labelHeight: CGFloat = 22
        let blockHeight = labelHeight + gap + quoteHeight + gap + 1 + gap + labelHeight
        var y = bounds.midY + blockHeight / 2
        let x = bounds.midX - width / 2

        y -= labelHeight
        label.draw(in: NSRect(x: x, y: y, width: width, height: labelHeight))
        y -= gap + quoteHeight
        quote.draw(with: NSRect(x: x, y: y, width: width, height: quoteHeight), options: [.usesLineFragmentOrigin])
        y -= gap + 1
        Self.ember.withAlphaComponent(0.6).setFill()
        NSRect(x: bounds.midX - 40, y: y, width: 80, height: 1).fill()
        y -= gap + labelHeight
        tally.draw(in: NSRect(x: x, y: y, width: width, height: labelHeight))
    }

    private func font(_ name: String, _ size: CGFloat, fallback: NSFontDescriptor.SystemDesign = .default) -> NSFont {
        if let font = NSFont(name: name, size: size) { return font }
        let base = NSFont.systemFont(ofSize: size)
        return base.fontDescriptor.withDesign(fallback).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    private func attributed(_ text: String, font: NSFont, color: NSColor, kern: CGFloat, lineHeight: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineHeightMultiple = lineHeight
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .kern: kern, .paragraphStyle: paragraph,
        ])
    }
}
