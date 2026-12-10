import AppKit

/// Black windows over every screen, shown while a hand is at the head.
@MainActor
final class Blackout {
    static let level = NSWindow.Level.screenSaver
    private var windows: [NSWindow] = []

    var isShown: Bool { !windows.isEmpty }

    func show() {
        guard windows.isEmpty else { return }
        windows = NSScreen.screens.map(makeWindow)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            for window in windows { window.animator().alphaValue = 1 }
        }
    }

    func hide() {
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            for window in closing { window.animator().alphaValue = 0 }
        }, completionHandler: {
            for window in closing { window.orderOut(nil) }
        })
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = Self.level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .black
        window.alphaValue = 0
        window.hasShadow = false

        let label = NSTextField(labelWithString: "Hände weg vom Kopf.")
        label.font = .systemFont(ofSize: 28, weight: .medium)
        label.textColor = NSColor(white: 0.45, alpha: 1)
        label.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        window.contentView = content
        window.setFrame(screen.frame, display: false)
        window.orderFrontRegardless()
        return window
    }
}
