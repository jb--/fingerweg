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
    private let lockTimes = [10, 30, 60, 120, 300]

    private let defaults = UserDefaults.standard
    private let camera = Camera()
    private let blackout = Blackout()
    private let monitor = Monitor()
    private var statusItem: NSStatusItem?
    private var hitStreak = 0
    private var lastTouch: Date?
    /// A hand was at a head and the screen stays black until it has been away for `releaseDelay`.
    private var touchLocked = false
    private var previewUntil: Date?
    private var headcount = Headcount()
    private var people = 0
    private var tick: Timer?

    private var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    private var tvMode: Bool {
        get { defaults.bool(forKey: "tv-mode") }
        set { defaults.set(newValue, forKey: "tv-mode") }
    }

    private var lockSeconds: Int {
        let seconds = defaults.integer(forKey: "lock-seconds")
        return lockTimes.contains(seconds) ? seconds : 30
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
        tick = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        camera.stop()
    }

    // MARK: Detection

    private func handle(_ sighting: Sighting) {
        let analysis = Detector.analyze(sighting, settings: settings)
        people = analysis.heads.count
        if analysis.touching {
            hitStreak += 1
            lastTouch = Date()
        } else {
            hitStreak = 0
        }
        evaluate()

        if monitor.isOpen {
            monitor.update(sighting, analysis: analysis, status: monitorStatus())
        }
    }

    /// Decides whether the screen is black. Runs on every frame and on a timer,
    /// so locks also end when the camera delivers nothing.
    private func evaluate() {
        let now = Date()
        var startedBy: [String]?

        if enabled, !touchLocked, hitStreak >= triggerFrames {
            touchLocked = true
            defaults.set(defaults.integer(forKey: todayKey) + 1, forKey: todayKey)
            startedBy = Sayings.all
        }
        if touchLocked, !enabled || lastTouch.map({ now.timeIntervalSince($0) > releaseDelay }) ?? true {
            touchLocked = false
        }

        if enabled, tvMode {
            if headcount.update(people: people, now: now, lockSeconds: Double(lockSeconds)), startedBy == nil {
                startedBy = Sayings.missing
            }
        } else if headcount.expected > 0 || headcount.isLocked {
            headcount.reset()
        }

        let preview = previewUntil.map { now < $0 } ?? false
        if !preview { previewUntil = nil }
        let black = touchLocked || headcount.isLocked || preview

        if black, !blackout.isShown {
            blackout.show(sayings: startedBy ?? Sayings.all, footer: footer(now: now))
        } else if black {
            blackout.setFooter(footer(now: now))
        } else if blackout.isShown {
            blackout.hide()
        }
    }

    private func footer(now: Date) -> String {
        if let until = headcount.lockedUntil {
            let seconds = max(0, Int(until.timeIntervalSince(now).rounded(.up)))
            return "Weiter, wenn alle zurück sind – spätestens in \(seconds) s"
        }
        let count = defaults.integer(forKey: todayKey)
        switch count {
        case 0: return "Heute noch keinmal"
        case 1: return "Heute das erste Mal"
        default: return "Heute schon \(count)-mal"
        }
    }

    private func monitorStatus() -> String {
        var parts = ["Bildschirm: " + (blackout.isShown ? "SCHWARZ" : (enabled ? "aktiv" : "aus"))]
        if tvMode {
            var tv = "TV: \(people)/\(headcount.expected) Personen"
            if let until = headcount.lockedUntil {
                tv += ", gesperrt noch \(max(0, Int(until.timeIntervalSinceNow.rounded(.up)))) s"
            }
            parts.append(tv)
        }
        parts.append("heute ertappt: \(defaults.integer(forKey: todayKey))×")
        return parts.joined(separator: "    ")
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
                try camera.start(deviceID: defaults.string(forKey: "camera"), highResolution: tvMode)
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
        let tv = item("TV-Modus", #selector(toggleTVMode))
        tv.state = tvMode ? .on : .off
        menu.addItem(tv)
        if tvMode {
            let status = NSMenuItem(title: "Personen: \(people) von \(headcount.expected) erwartet", action: nil, keyEquivalent: "")
            status.isEnabled = false
            status.indentationLevel = 1
            menu.addItem(status)

            let recount = item("Neu zählen", #selector(recount))
            recount.indentationLevel = 1
            menu.addItem(recount)

            let lockMenu = NSMenu()
            for seconds in lockTimes {
                let title = seconds < 60 ? "\(seconds) Sekunden" : seconds == 60 ? "1 Minute" : "\(seconds / 60) Minuten"
                let entry = item(title, #selector(selectLockTime))
                entry.representedObject = seconds
                entry.state = seconds == lockSeconds ? .on : .off
                lockMenu.addItem(entry)
            }
            let lockItem = NSMenuItem(title: "Sperre, wenn wer fehlt", action: nil, keyEquivalent: "")
            lockItem.submenu = lockMenu
            lockItem.indentationLevel = 1
            menu.addItem(lockItem)
        }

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
        evaluate()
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
        previewUntil = Date().addingTimeInterval(3)
        evaluate()
    }

    @objc private func toggleTVMode() {
        tvMode.toggle()
        headcount.reset()
        evaluate()
        updateCamera()
    }

    @objc private func recount() {
        headcount.reset()
        evaluate()
    }

    @objc private func selectLockTime(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? Int, forKey: "lock-seconds")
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
