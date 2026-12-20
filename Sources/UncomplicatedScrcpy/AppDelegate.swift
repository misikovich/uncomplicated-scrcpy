import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = DeviceMonitor()
    private let sessions = SessionManager()
    private var settings = StreamSettings.load()
    private var statusItem: NSStatusItem!
    private var forceVisible = false
    private var signalSources: [DispatchSourceSignal] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        CaptureNotifications.shared.register()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Route termination signals through NSApp so adb and scrcpy children aren't orphaned.
        signalSources = [SIGTERM, SIGINT, SIGHUP].map { sig in
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            return source
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.behavior = []
        statusItem.menu = menu

        monitor.onChange = { [weak self] _ in self?.refreshStatusItem() }
        monitor.onReady = { [weak self] device in
            if AppPreferences.autoStreamSerials.contains(device.serial) {
                self?.startSharing(device)
            }
        }
        sessions.onChange = { [weak self] in self?.refreshStatusItem() }
        sessions.onFailure = { [weak self] name, log in
            let tail = log.split(whereSeparator: \.isNewline).suffix(12).joined(separator: "\n")
            self?.showAlert(title: "Screen sharing with \(name) stopped",
                            message: tail.isEmpty ? "scrcpy exited with an error." : tail)
        }

        monitor.start()
        refreshStatusItem()
        showWelcomeIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        sessions.stopAll()
        monitor.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        revealMenu()
        return false
    }

    func menuDidClose(_ menu: NSMenu) {
        guard forceVisible else { return }
        forceVisible = false
        refreshStatusItem()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let devices = monitor.devices
        let missing = [(Tools.scrcpy, "scrcpy"), (Tools.adb, "adb")].compactMap { $0.0 == nil ? $0.1 : nil }
        var items: [NSMenuItem] = missing.isEmpty ? [] : [
            ActionItem("\(missing.joined(separator: " and ")) not found", symbol: "exclamationmark.triangle"),
            ActionItem("Reinstall Uncomplicated Scrcpy from the DMG", symbol: "arrow.down.app"),
            .separator(),
        ]

        items.append(.sectionHeader(title: devices.count > 1 ? "Phones" : "Phone"))
        if devices.isEmpty {
            items.append(ActionItem("No phone connected", subtitle: "Connect over USB with USB debugging on", image: Self.circleIcon("cable.connector")))
        }
        for device in devices {
            let (subtitle, symbol, active, action): (String, String, Bool, (() -> Void)?) = switch device.state {
            case .device where sessions.isRunning(device.serial):
                ("Streaming · click to stop", "stop.fill", true, { [weak self] in self?.sessions.stop(device.serial) })
            case .device:
                ("\(device.isUSB ? "USB" : "Wi‑Fi") · click to share screen", "play.fill", false, { [weak self] in self?.startSharing(device) })
            case .unauthorized: ("Unlock the phone and tap “Allow”", "lock.fill", false, nil)
            case .offline:      ("Offline · reconnect the cable", "bolt.horizontal", false, nil)
            default:            ("Connecting…", "hourglass", false, nil)
            }
            items.append(ActionItem(device.displayName, subtitle: subtitle, image: Self.circleIcon(symbol, active: active), handler: action))
            if device.state == .device {
                let serial = device.serial
                let enabled = AppPreferences.autoStreamSerials.contains(serial)
                items.append(ActionItem("Auto-Stream on Connect", checked: enabled) {
                    if enabled { AppPreferences.autoStreamSerials.remove(serial) }
                    else { AppPreferences.autoStreamSerials.insert(serial) }
                })
            }
        }

        let sizes = devices.compactMap(\.displaySize)
        let size = sizes.first.flatMap { first in sizes.allSatisfy { $0 == first } ? first : nil }
        func qualityTitle(_ quality: StreamSettings.Quality) -> String {
            guard let (width, height) = size else { return "Quality" }
            let longest = max(width, height)
            guard let maxSize = quality.maxSize, maxSize < longest else { return "Quality · \(width)×\(height)" }
            // scrcpy scales the longest side to maxSize and keeps dimensions multiples of 8.
            let scaled = Int((Double(min(width, height)) * Double(maxSize) / Double(longest)).rounded()) & ~7
            let (w, h) = width <= height ? (scaled, maxSize) : (maxSize, scaled)
            return "Quality · \(w)×\(h)"
        }

        let qualities = StreamSettings.Quality.allCases, rates = StreamSettings.frameRateOptions
        let qualityHeader = NSMenuItem.sectionHeader(title: qualityTitle(settings.quality))
        let loginEnabled = SMAppService.mainApp.status == .enabled
        menu.items = items + [
            .separator(),
            qualityHeader,
            ActionItem(view: GlassStepSlider(
                stops: qualities.map(\.title), selected: settings.quality.rawValue,
                onChange: { qualityHeader.title = qualityTitle(qualities[$0]) },
                onCommit: { [weak self] i in self?.updateSettings { $0.quality = qualities[i] } }
            )),
            .sectionHeader(title: "Frame Rate"),
            ActionItem(view: GlassStepSlider(
                stops: rates.map { "\($0) fps" },
                selected: rates.firstIndex(of: settings.effectiveFps) ?? rates.count - 1
            ) { [weak self] i in self?.updateSettings { $0.maxFps = rates[i] } }),
            .separator(),
            settingToggle("Phone Audio", symbol: "speaker.wave.2", \.audio),
            .separator(),
            ActionItem("Options", symbol: "gearshape", submenu: [
                ActionItem("Save Captures To…", subtitle: AppPreferences.captureFolder.path,
                           symbol: "folder") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.directoryURL = AppPreferences.captureFolder
                    panel.prompt = "Choose"
                    NSApp.activate()
                    if panel.runModal() == .OK, let folder = panel.url {
                        AppPreferences.captureFolder = folder
                    }
                },
                settingToggle("Keep Phone Awake", \.stayAwake),
                settingToggle("Window Always on Top", \.alwaysOnTop),
                .separator(),
                ActionItem("Launch at Login", checked: loginEnabled) { [weak self] in
                    do { try loginEnabled ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register() }
                    catch { self?.showAlert(title: "Couldn’t change Launch at Login",
                                            message: "\(error.localizedDescription)\n\nMove the app to /Applications and try again.") }
                },
                ActionItem("Show Icon When No Phone Is Connected", checked: AppPreferences.alwaysShowIcon) { [weak self] in
                    AppPreferences.alwaysShowIcon.toggle()
                    self?.refreshStatusItem()
                },
            ]),
            ActionItem("Quit", symbol: "power", key: "q") { NSApp.terminate(nil) },
        ]
    }

    private func revealMenu() {
        forceVisible = true
        refreshStatusItem()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }
    }

    private func refreshStatusItem() {
        let devices = monitor.devices, sharing = sessions.hasRunningSessions
        statusItem.isVisible = AppPreferences.alwaysShowIcon || forceVisible || !devices.isEmpty || sharing
        statusItem.button?.image = Self.symbol(sharing ? "stop.fill" : "play.fill", size: 13,
            color: sharing ? .systemRed : nil, label: sharing ? "Stop screen sharing" : "Start screen sharing")
        let ready = devices.filter { $0.state == .device }
        statusItem.button?.toolTip = sharing ? "Sharing screen"
            : ready.count == 1 ? "\(ready[0].displayName) connected"
            : !ready.isEmpty ? "\(ready.count) phones connected"
            : "Uncomplicated Scrcpy"
    }

    private func startSharing(_ device: AdbDevice) {
        do { try sessions.start(device: device, settings: settings) }
        catch { showAlert(title: "Couldn’t start screen sharing", message: error.localizedDescription) }
    }

    private func settingToggle(_ title: String, symbol: String? = nil, _ keyPath: WritableKeyPath<StreamSettings, Bool>) -> NSMenuItem {
        ActionItem(title, symbol: symbol, checked: settings[keyPath: keyPath]) { [weak self] in
            self?.updateSettings { $0[keyPath: keyPath].toggle() }
        }
    }

    private func updateSettings(_ change: (inout StreamSettings) -> Void) {
        change(&settings)
        settings.save()
        for device in monitor.devices where sessions.isRunning(device.serial) {
            sessions.restart(device: device, settings: settings) { [weak self] error in
                self?.showAlert(title: "Couldn’t restart screen sharing", message: error.localizedDescription)
            }
        }
    }

    private static func symbol(_ name: String, size: CGFloat, color: NSColor? = nil, label: String? = nil) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        if let color { config = config.applying(.init(paletteColors: [color])) }
        return NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(config)
    }

    private static func circleIcon(_ name: String, active: Bool = false) -> NSImage {
        NSImage(size: NSSize(width: 26, height: 26), flipped: false) { rect in
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
            if let glyph = symbol(name, size: active ? 13 : 12, color: active ? .systemRed : .labelColor) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: (rect.width - g.width) / 2, y: (rect.height - g.height) / 2, width: g.width, height: g.height))
            }
            return true
        }
    }

    private func showWelcomeIfNeeded() {
        guard !AppPreferences.welcomeShown else { return }
        AppPreferences.welcomeShown = true
        let message = """
            It lives in the background. When you connect an Android phone with USB debugging \
            enabled, a phone icon appears in the menu bar — click it to pick a resolution and \
            frame rate and start screen sharing.

            To open the menu without a phone connected, open the app again from Finder or Spotlight.
            """
        if showAlert(title: "Uncomplicated Scrcpy is running", message: message,
                     buttons: ["Launch at Login", "Not Now"]) == .alertFirstButtonReturn {
            try? SMAppService.mainApp.register()
        }
        if monitor.devices.isEmpty { revealMenu() }
    }

    @discardableResult
    private func showAlert(title: String, message: String, buttons: [String] = []) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        return alert.runModal()
    }
}

final class ActionItem: NSMenuItem {
    private let handler: (() -> Void)?

    init(_ title: String = "", subtitle: String? = nil, symbol: String? = nil, image: NSImage? = nil,
         checked: Bool = false, key: String = "", submenu: [NSMenuItem]? = nil, view: NSView? = nil,
         handler: (() -> Void)? = nil) {
        self.handler = handler
        super.init(title: title, action: handler == nil ? nil : #selector(fire), keyEquivalent: key)
        target = handler == nil ? nil : self
        self.subtitle = subtitle
        state = checked ? .on : .off
        self.image = image ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        self.view = view
        if let submenu {
            self.submenu = NSMenu()
            self.submenu?.items = submenu
        }
        isEnabled = handler != nil || submenu != nil || view != nil
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler?() }
}
