import AppKit

// A menu-bar-only app: no Dock icon, no main window. The status item appears
// only while an Android device is visible to adb.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
