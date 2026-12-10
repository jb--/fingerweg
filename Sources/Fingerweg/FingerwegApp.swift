import AppKit
import AVFoundation
import CoreGraphics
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
    private var television: TelevisionGate?
    private var televisionTimer: Timer?
    private var televisionCameraError: String?
    private var televisionDisplayID: CGDirectDisplayID?

    private var viewerCount: Int {
        let saved = defaults.integer(forKey: "tv-viewers")
        return TelevisionGate.viewerRange.contains(saved) ? saved : 1
    }

    private var televisionScreen: NSScreen? {
        let screens = NSScreen.screens
        if let televisionDisplayID {
            return screens.first { $0.displayID == televisionDisplayID }
        }
        return screens.first { screen in
            screen.displayID.map { CGDisplayIsBuiltin($0) == 0 } ?? false
        } ?? screens.first
    }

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

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        refreshTelevision()
    }

    // MARK: Detection

    private func handle(_ sighting: Sighting) {
        if television != nil {
            if televisionCameraError == nil {
                television?.observe(sighting.television, now: ProcessInfo.processInfo.systemUptime)
            }
            if monitor.isOpen {
                let hits = sighting.television?.mouthHits ?? []
                monitor.update(sighting,
                               analysis: Analysis(mouths: sighting.television?.mouths ?? [],
                                                  reason: hits.isEmpty ? nil : "Finger am Mund", hits: hits),
                               status: "")
            }
            refreshTelevision()
            return
        }
        guard sighting.television == nil else { return }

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

    private func refreshTelevision() {
        guard let television else { return }
        let state = television.status(at: ProcessInfo.processInfo.systemUptime)
        if state == .unlocked, televisionCameraError == nil {
            blackout.hideTelevision()
            if monitor.isOpen { monitor.updateStatus("TV-Modus · Bild frei") }
            return
        }

        let message: String
        switch state {
        case .waitingForCamera: message = "Warte auf die Kamera."
        case .wrongFaceCount(let visible): message = "Gesichter im Bild: \(visible) / \(television.expectedViewers)"
        case .mouthNotVisible: message = "Alle Gesichter und Münder müssen gut sichtbar sein."
        case .fingerAtMouth: message = "Finger aus dem Mund nehmen."
        case .checking, .unlocked: message = "Kurz stillhalten …"
        }
        let detail = televisionCameraError ?? message
        if monitor.isOpen { monitor.updateStatus("TV-Modus · \(detail)") }
        if let televisionScreen {
            blackout.showTelevision(on: televisionScreen, message: detail, target: self,
                                     stopAction: #selector(stopTelevision(_:)))
        } else {
            blackout.hideTelevision()
        }
    }

    /// Runs the camera while either mode or the monitor needs it.
    private func updateCamera() {
        guard enabled || television != nil || monitor.isOpen else {
            camera.stop()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            do {
                let changed = try camera.start(deviceID: defaults.string(forKey: "camera"),
                                               televisionMode: television != nil)
                if let television, changed || televisionCameraError != nil {
                    self.television = TelevisionGate(expectedViewers: television.expectedViewers,
                                                     startedAt: ProcessInfo.processInfo.systemUptime)
                }
                televisionCameraError = nil
                refreshTelevision()
            } catch {
                reportCameraError("Die Kamera konnte nicht gestartet werden.", detail: error.localizedDescription)
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { self.updateCamera() }
            }
        default:
            reportCameraError("Fingerweg darf die Kamera nicht benutzen.",
                              detail: "Erlaube den Zugriff unter Systemeinstellungen → Datenschutz & Sicherheit → Kamera und starte Fingerweg neu.")
        }
    }

    private func reportCameraError(_ message: String, detail: String) {
        if television != nil {
            televisionCameraError = message
            refreshTelevision()
        } else {
            showError(message, detail: detail)
        }
    }

    private func updateIcon() {
        let name = television != nil ? "tv" : (enabled ? "hand.raised" : "hand.raised.slash")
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

        let toggle = item(television == nil ? "Aktiv" : "Aktiv (Standardmodus)", #selector(toggleEnabled))
        toggle.state = enabled ? .on : .off
        menu.addItem(toggle)
        menu.addItem(item("Monitor öffnen", #selector(openMonitor)))
        if television == nil { menu.addItem(item("Schwarzbild testen", #selector(previewBlackout))) }
        addSubmenu("TV-Modus", makeTelevisionMenu(), to: menu)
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

    private func makeTelevisionMenu() -> NSMenu {
        let menu = NSMenu()
        if let television {
            let count = NSMenuItem(title: "Zuschauer: \(television.expectedViewers)", action: nil, keyEquivalent: "")
            count.isEnabled = false
            menu.addItem(count)
            menu.addItem(item("TV-Modus beenden", #selector(stopTelevision(_:))))
            return menu
        }

        let viewers = NSMenu()
        for count in TelevisionGate.viewerRange {
            let entry = item(count == 1 ? "1 Person" : "\(count) Personen", #selector(selectViewerCount(_:)))
            entry.tag = count
            entry.state = count == viewerCount ? .on : .off
            viewers.addItem(entry)
        }
        addSubmenu("Zuschauer", viewers, to: menu)

        let displays = NSMenu()
        let automatic = item("Automatisch", #selector(selectTelevisionDisplay(_:)))
        automatic.state = televisionDisplayID == nil ? .on : .off
        displays.addItem(automatic)
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let entry = item(screen.localizedName, #selector(selectTelevisionDisplay(_:)))
            entry.representedObject = id
            entry.state = id == televisionDisplayID ? .on : .off
            displays.addItem(entry)
        }
        addSubmenu("Bildschirm", displays, to: menu)
        menu.addItem(item("TV-Modus starten", #selector(startTelevision)))
        return menu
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
        guard television == nil, !blackout.isShown else { return }
        blackout.show(count: defaults.integer(forKey: todayKey))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.releaseTimer == nil else { return }
            self.blackout.hide()
        }
    }

    @objc private func selectCamera(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "camera")
        if let television {
            self.television = TelevisionGate(expectedViewers: television.expectedViewers,
                                             startedAt: ProcessInfo.processInfo.systemUptime)
            televisionCameraError = nil
            refreshTelevision()
        }
        updateCamera()
    }

    @objc private func selectViewerCount(_ sender: NSMenuItem) {
        defaults.set(sender.tag, forKey: "tv-viewers")
    }

    @objc private func selectTelevisionDisplay(_ sender: NSMenuItem) {
        televisionDisplayID = sender.representedObject as? CGDirectDisplayID
    }

    @objc private func startTelevision() {
        guard television == nil else { return }
        guard televisionScreen != nil else {
            showError("Der gewählte Bildschirm ist nicht verfügbar.",
                      detail: "Wähle unter TV-Modus → Bildschirm einen angeschlossenen Bildschirm.")
            return
        }
        television = TelevisionGate(expectedViewers: viewerCount, startedAt: ProcessInfo.processInfo.systemUptime)
        releaseTimer?.invalidate()
        releaseTimer = nil
        blackout.hide()
        updateIcon()
        refreshTelevision()
        updateCamera()

        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTelevision() }
        }
        televisionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func stopTelevision(_ sender: Any?) {
        guard television != nil else { return }
        televisionTimer?.invalidate()
        televisionTimer = nil
        television = nil
        televisionCameraError = nil
        hitStreak = 0
        lastTouch = nil
        blackout.hideTelevision()
        updateIcon()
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

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
