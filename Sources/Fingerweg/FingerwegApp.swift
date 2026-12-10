import AppKit
import AVFoundation
import ServiceManagement

@main
@MainActor
enum FingerwegApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = FingerwegDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class FingerwegDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Frames in a row with a hand at the head before the screen goes black (~0.3 s).
    private let triggerFrames = 3
    /// Seconds without a hand at the head before the screen comes back.
    private let releaseDelay = 0.8
    private let zones: [(String, Double)] = [("Klein", 0.7), ("Normal", 1), ("Groß", 1.4)]

    private let defaults = UserDefaults.standard
    private let camera = Camera()
    private let blackout = Blackout()
    private let monitor = Monitor()
    private var statusItem: NSStatusItem?
    private var hitStreak = 0
    private var lastTouch: Date?
    private var releaseTimer: Timer?

    private var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    private var settings: DetectorSettings {
        DetectorSettings(
            zoneScale: defaults.object(forKey: "zone-scale") as? Double ?? 1,
            elbowSignal: defaults.object(forKey: "elbow-signal") as? Bool ?? true
        )
    }

    private var todayKey: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "count-" + formatter.string(from: Date())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateIcon()

        camera.onSighting = { [weak self] sighting in self?.handle(sighting) }
        monitor.onClose = { [weak self] in
            self?.camera.setWantsImage(false)
            self?.updateCamera()
        }
        updateCamera()
    }

    func applicationWillTerminate(_ notification: Notification) {
        camera.stop()
    }

    // MARK: Detection

    private func handle(_ sighting: Sighting) {
        let analysis = Detector.analyze(sighting, settings: settings)
        if analysis.touching {
            hitStreak += 1
            lastTouch = Date()
        } else {
            hitStreak = 0
        }

        if enabled, !blackout.isShown, hitStreak >= triggerFrames {
            let count = defaults.integer(forKey: todayKey) + 1
            defaults.set(count, forKey: todayKey)
            blackout.show(count: count)
            releaseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseIfClear() }
            }
        }
        releaseIfClear()

        if monitor.isOpen {
            let state = blackout.isShown ? "SCHWARZ" : (enabled ? "aktiv" : "aus")
            monitor.update(sighting, analysis: analysis,
                           status: "Bildschirm: \(state)    heute ertappt: \(defaults.integer(forKey: todayKey))×")
        }
    }

    private func releaseIfClear() {
        guard blackout.isShown else { return }
        let clear = lastTouch.map { Date().timeIntervalSince($0) > releaseDelay } ?? true
        if clear || !enabled {
            blackout.hide()
            releaseTimer?.invalidate()
            releaseTimer = nil
        }
    }

    /// Runs the camera while detection is on or the monitor is open.
    private func updateCamera() {
        guard enabled || monitor.isOpen else {
            camera.stop()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            do {
                try camera.start(deviceID: defaults.string(forKey: "camera"))
            } catch {
                showError("Die Kamera konnte nicht gestartet werden.", detail: error.localizedDescription)
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { self.updateCamera() }
            }
        default:
            showError("Fingerweg darf die Kamera nicht benutzen.",
                      detail: "Erlaube den Zugriff unter Systemeinstellungen → Datenschutz & Sicherheit → Kamera und starte Fingerweg neu.")
        }
    }

    private func updateIcon() {
        let name = enabled ? "hand.raised" : "hand.raised.slash"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Fingerweg")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let count = NSMenuItem(title: "Heute ertappt: \(defaults.integer(forKey: todayKey))×", action: nil, keyEquivalent: "")
        count.isEnabled = false
        menu.addItem(count)
        menu.addItem(.separator())

        let toggle = item("Aktiv", #selector(toggleEnabled))
        toggle.state = enabled ? .on : .off
        menu.addItem(toggle)
        menu.addItem(item("Monitor öffnen", #selector(openMonitor)))
        menu.addItem(item("Schwarzbild testen", #selector(previewBlackout)))
        menu.addItem(.separator())

        let cameraMenu = NSMenu()
        let selected = defaults.string(forKey: "camera")
        let devices = Camera.devices
        for device in devices {
            let entry = item(device.localizedName, #selector(selectCamera))
            entry.representedObject = device.uniqueID
            let isDefault = selected == nil && device == devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
            entry.state = device.uniqueID == selected || isDefault ? .on : .off
            cameraMenu.addItem(entry)
        }
        addSubmenu("Kamera", cameraMenu, to: menu)

        let zoneMenu = NSMenu()
        let scale = settings.zoneScale
        for (title, value) in zones {
            let entry = item(title, #selector(selectZone))
            entry.representedObject = value
            entry.state = value == scale ? .on : .off
            zoneMenu.addItem(entry)
        }
        addSubmenu("Kopfzone", zoneMenu, to: menu)

        let elbow = item("Hand hinterm Kopf (Ellbogen)", #selector(toggleElbow))
        elbow.state = settings.elbowSignal ? .on : .off
        menu.addItem(elbow)

        menu.addItem(.separator())
        let login = item("Bei Anmeldung starten", #selector(toggleLoginItem))
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.state = .mixed
        default: login.state = .off
        }
        menu.addItem(login)
        menu.addItem(NSMenuItem(title: "Fingerweg beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func addSubmenu(_ title: String, _ submenu: NSMenu, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        updateIcon()
        releaseIfClear()
        updateCamera()
    }

    @objc private func openMonitor() {
        monitor.show()
        camera.setWantsImage(true)
        updateCamera()
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showError("Der Autostart konnte nicht geändert werden.", detail: error.localizedDescription)
        }
    }

    @objc private func previewBlackout() {
        guard !blackout.isShown else { return }
        blackout.show(count: defaults.integer(forKey: todayKey))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.releaseTimer == nil else { return }
            self.blackout.hide()
        }
    }

    @objc private func selectCamera(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "camera")
        updateCamera()
    }

    @objc private func selectZone(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? Double, forKey: "zone-scale")
    }

    @objc private func toggleElbow() {
        defaults.set(!settings.elbowSignal, forKey: "elbow-signal")
    }

    private func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
