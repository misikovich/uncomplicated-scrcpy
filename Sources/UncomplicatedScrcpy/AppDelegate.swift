import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = DeviceMonitor()
    private let sessions = SessionManager()
    private var settings = StreamSettings.load()
    private var statusItem: NSStatusItem!
    /// Keeps the icon visible while the user explicitly opened the app with no phone attached.
    private var forceVisible = false
    private var signalSources: [DispatchSourceSignal] = []

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSignalHandlers()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.behavior = []
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        monitor.onChange = { [weak self] _ in self?.refreshStatusItem() }
        sessions.onChange = { [weak self] in self?.refreshStatusItem() }
        sessions.onFailure = { [weak self] name, log in self?.showScrcpyFailure(deviceName: name, log: log) }

        monitor.start()
        refreshStatusItem()
        showWelcomeIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        sessions.stopAll()
        monitor.stop()
    }

    /// SIGTERM (pkill, logout, launchd) skips applicationWillTerminate by default,
    /// which would orphan the adb watcher and any scrcpy windows. Route it through
    /// the normal termination path instead.
    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) while it runs in the
    /// background reveals the menu even when no phone is connected.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        revealMenu()
        return false
    }

    private func revealMenu() {
        forceVisible = true
        refreshStatusItem()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }
    }

    // MARK: - Status item

    private func refreshStatusItem() {
        let devices = monitor.devices
        statusItem.isVisible = AppPreferences.alwaysShowIcon || forceVisible
            || !devices.isEmpty || sessions.hasRunningSessions

        let sharing = sessions.hasRunningSessions
        // Idle: a template play glyph that follows the menu bar's tint.
        // Streaming: a red stop glyph, so it's obvious the phone is being mirrored.
        var config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if sharing { config = config.applying(.init(paletteColors: [.systemRed])) }
        let image = NSImage(systemSymbolName: sharing ? "stop.fill" : "play.fill",
                            accessibilityDescription: sharing ? "Stop screen sharing" : "Start screen sharing")?
            .withSymbolConfiguration(config)
        image?.isTemplate = !sharing
        statusItem.button?.image = image

        let ready = devices.filter { $0.state == .device }
        if sharing {
            statusItem.button?.toolTip = "Sharing screen"
        } else if let first = ready.first {
            statusItem.button?.toolTip = ready.count == 1 ? "\(first.displayName) connected" : "\(ready.count) phones connected"
        } else {
            statusItem.button?.toolTip = "Uncomplicated Scrcpy"
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        buildDeviceSection(into: menu)
        menu.addItem(.separator())
        buildSettingsSection(into: menu)
        menu.addItem(.separator())
        buildAppSection(into: menu)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard forceVisible else { return }
        forceVisible = false
        refreshStatusItem()
    }

    // MARK: - Menu: devices

    private func buildDeviceSection(into menu: NSMenu) {
        let devices = monitor.devices

        if Tools.scrcpy == nil || Tools.adb == nil {
            let missing = [Tools.scrcpy == nil ? "scrcpy" : nil, Tools.adb == nil ? "adb" : nil].compactMap { $0 }
            menu.addItem(disabled: "\(missing.joined(separator: " and ")) not found", symbol: "exclamationmark.triangle")
            menu.addItem(ActionItem("Copy Install Command (brew install scrcpy)", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew install scrcpy android-platform-tools", forType: .string)
            })
            menu.addItem(.separator())
        }

        menu.addItem(NSMenuItem.sectionHeader(title: devices.count > 1 ? "Phones" : "Phone"))

        if devices.isEmpty {
            let item = NSMenuItem(title: "No phone connected", action: nil, keyEquivalent: "")
            item.subtitle = "Connect over USB with USB debugging on"
            item.image = Self.circleIcon("cable.connector", active: false)
            item.isEnabled = false
            menu.addItem(item)
            return
        }

        for device in devices {
            let transport = device.isUSB ? "USB" : "Wi‑Fi"
            let item: NSMenuItem
            switch device.state {
            case .device where sessions.isRunning(device.serial):
                item = ActionItem(device.displayName) { [weak self] in self?.sessions.stop(device.serial) }
                item.subtitle = "Streaming · click to stop"
                item.image = Self.circleIcon("stop.fill", active: true)
            case .device:
                item = ActionItem(device.displayName) { [weak self] in self?.startSharing(device) }
                item.subtitle = "\(transport) · click to share screen"
                item.image = Self.circleIcon("play.fill", active: false)
            case .unauthorized:
                item = NSMenuItem(title: device.displayName, action: nil, keyEquivalent: "")
                item.subtitle = "Unlock the phone and tap “Allow”"
                item.image = Self.circleIcon("lock.fill", active: false)
                item.isEnabled = false
            case .offline:
                item = NSMenuItem(title: device.displayName, action: nil, keyEquivalent: "")
                item.subtitle = "Offline · reconnect the cable"
                item.image = Self.circleIcon("bolt.horizontal", active: false)
                item.isEnabled = false
            default:
                item = NSMenuItem(title: device.displayName, action: nil, keyEquivalent: "")
                item.subtitle = "Connecting…"
                item.image = Self.circleIcon("hourglass", active: false)
                item.isEnabled = false
            }
            menu.addItem(item)
        }
    }

    /// A round badge like the macOS audio menu. The circle is always a neutral,
    /// translucent fill so the menu's Liquid Glass shows through it; only the
    /// glyph carries colour (a red stop square while streaming). Drawn lazily so
    /// the colours follow light/dark mode.
    private static func circleIcon(_ symbol: String, active: Bool) -> NSImage {
        let size = NSSize(width: 26, height: 26)
        return NSImage(size: size, flipped: false) { rect in
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let config = NSImage.SymbolConfiguration(pointSize: active ? 13 : 12, weight: .semibold)
                .applying(.init(paletteColors: [active ? .systemRed : .labelColor]))
            if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: (rect.width - g.width) / 2, y: (rect.height - g.height) / 2,
                                      width: g.width, height: g.height))
            }
            return true
        }
    }

    private func startSharing(_ device: AdbDevice) {
        do {
            try sessions.start(device: device, settings: settings)
        } catch {
            showError(title: "Couldn’t start screen sharing", message: error.localizedDescription)
        }
    }

    // MARK: - Menu: stream settings

    private func buildSettingsSection(into menu: NSMenu) {
        let size = referenceDisplaySize()
        let qualities = StreamSettings.Quality.allCases
        let qualityHeader = NSMenuItem.sectionHeader(title: qualityHeaderTitle(settings.quality, size: size))
        menu.addItem(qualityHeader)
        menu.addItem(viewItem(GlassStepSlider(
            stops: qualities.map(\.title),
            selected: settings.quality.rawValue,
            onChange: { [weak self] index in
                // Live preview of the resulting resolution while dragging.
                qualityHeader.title = self?.qualityHeaderTitle(qualities[index], size: size) ?? "Quality"
            },
            onCommit: { [weak self] index in
                self?.updateSettings { $0.quality = qualities[index] }
            }
        )))

        let rates = StreamSettings.frameRateOptions
        let currentRate = rates.firstIndex(of: settings.effectiveFps) ?? rates.count - 1
        menu.addItem(NSMenuItem.sectionHeader(title: "Frame Rate"))
        menu.addItem(viewItem(GlassStepSlider(
            stops: rates.map { "\($0) fps" },
            selected: currentRate,
            onCommit: { [weak self] index in
                self?.updateSettings { $0.maxFps = rates[index] }
            }
        )))

        menu.addItem(.separator())
        menu.addItem(ActionItem("Phone Audio", symbol: "speaker.wave.2", checked: settings.audio) { [weak self] in
            self?.updateSettings { $0.audio.toggle() }
        })
    }

    private func viewItem(_ view: NSView) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = view
        return item
    }

    /// The display size used to describe quality levels. Only shown when all
    /// connected phones agree, to avoid misleading numbers.
    private func referenceDisplaySize() -> (width: Int, height: Int)? {
        let sizes = monitor.devices.compactMap(\.displaySize)
        guard let first = sizes.first,
              sizes.allSatisfy({ $0.width == first.width && $0.height == first.height }) else { return nil }
        return first
    }

    /// Section header for the quality slider, e.g. "Quality · 736×1600".
    private func qualityHeaderTitle(_ quality: StreamSettings.Quality, size: (width: Int, height: Int)?) -> String {
        guard let size else { return "Quality" }
        let longest = max(size.width, size.height)
        guard let maxSize = quality.maxSize, maxSize < longest else {
            return "Quality · \(size.width)×\(size.height)"
        }
        // scrcpy scales the longest side to maxSize and keeps dimensions multiples of 8.
        let shortest = min(size.width, size.height)
        let scaled = Int((Double(shortest) * Double(maxSize) / Double(longest)).rounded()) & ~7
        let (w, h) = size.width <= size.height ? (scaled, maxSize) : (maxSize, scaled)
        return "Quality · \(w)×\(h)"
    }

    /// Saves the change and restarts any running mirror so it takes effect right away.
    private func updateSettings(_ change: (inout StreamSettings) -> Void) {
        change(&settings)
        settings.save()
        let settings = self.settings
        for device in monitor.devices where sessions.isRunning(device.serial) {
            sessions.restart(device: device, settings: settings) { [weak self] error in
                self?.showError(title: "Couldn’t restart screen sharing", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Menu: app

    private func buildAppSection(into menu: NSMenu) {
        let options = NSMenu()
        options.addItem(ActionItem("Keep Phone Awake", checked: settings.stayAwake) { [weak self] in
            self?.updateSettings { $0.stayAwake.toggle() }
        })
        options.addItem(ActionItem("Window Always on Top", checked: settings.alwaysOnTop) { [weak self] in
            self?.updateSettings { $0.alwaysOnTop.toggle() }
        })
        options.addItem(.separator())
        let loginEnabled = SMAppService.mainApp.status == .enabled
        options.addItem(ActionItem("Launch at Login", checked: loginEnabled) { [weak self] in
            do {
                if loginEnabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                self?.showError(title: "Couldn’t change Launch at Login",
                                message: "\(error.localizedDescription)\n\nMove the app to /Applications and try again.")
            }
        })
        options.addItem(ActionItem("Show Icon When No Phone Is Connected", checked: AppPreferences.alwaysShowIcon) { [weak self] in
            AppPreferences.alwaysShowIcon.toggle()
            self?.refreshStatusItem()
        })
        menu.addItem(submenu: options, title: "Options", symbol: "gearshape")

        let quit = ActionItem("Quit", symbol: "power") { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    // MARK: - Alerts

    private func showWelcomeIfNeeded() {
        guard !AppPreferences.welcomeShown else { return }
        AppPreferences.welcomeShown = true

        let alert = NSAlert()
        alert.messageText = "Uncomplicated Scrcpy is running"
        alert.informativeText = """
        It lives in the background. When you connect an Android phone with USB debugging \
        enabled, a phone icon appears in the menu bar — click it to pick a resolution and \
        frame rate and start screen sharing.

        To open the menu without a phone connected, open the app again from Finder or Spotlight.
        """
        alert.addButton(withTitle: "Launch at Login")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            try? SMAppService.mainApp.register()
        }
        if monitor.devices.isEmpty { revealMenu() }
    }

    private func showScrcpyFailure(deviceName: String, log: String) {
        let tail = log.split(whereSeparator: \.isNewline).suffix(12).joined(separator: "\n")
        showError(title: "Screen sharing with \(deviceName) stopped",
                  message: tail.isEmpty ? "scrcpy exited with an error." : tail)
    }

    private func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}

// MARK: - Menu helpers

/// NSMenuItem that runs a closure, so menus can be rebuilt freely on each open.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}

private extension NSMenu {
    func addItem(disabled title: String, symbol: String? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        addItem(item)
    }

    func addItem(submenu: NSMenu, title: String, symbol: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.submenu = submenu
        addItem(item)
    }
}
