import AppKit

struct StreamSettings {
    enum Quality: Int, CaseIterable {
        case low, medium, native

        var title: String { String(describing: self).capitalized }
        var maxSize: Int? { [1024, 1600, nil][rawValue] }
        var baseBitRateMbps: Int { [4, 8, 16][rawValue] }
    }

    var quality: Quality = .native
    var maxFps = 60
    var audio = true
    var stayAwake = true
    var alwaysOnTop = false

    private var preferences: [String: Any] {
        ["quality": quality.rawValue, "maxFps": maxFps, "audio": audio,
         "stayAwake": stayAwake, "alwaysOnTop": alwaysOnTop]
    }

    static func load(from defaults: UserDefaults = .standard) -> StreamSettings {
        ["maxSize", "bitRateMbps", "turnScreenOff"].forEach(defaults.removeObject(forKey:))
        defaults.register(defaults: StreamSettings().preferences)
        return StreamSettings(
            quality: Quality(rawValue: defaults.integer(forKey: "quality")) ?? .native,
            maxFps: defaults.integer(forKey: "maxFps"),
            audio: defaults.bool(forKey: "audio"),
            stayAwake: defaults.bool(forKey: "stayAwake"),
            alwaysOnTop: defaults.bool(forKey: "alwaysOnTop")
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        for (key, value) in preferences { defaults.set(value, forKey: key) }
    }

    @MainActor static var frameRateOptions: [Int] {
        NSScreen.screens.contains { $0.maximumFramesPerSecond >= 120 } ? [30, 60, 120] : [30, 60]
    }

    // Preserve the saved rate when a high-refresh display disconnects.
    @MainActor var effectiveFps: Int { Self.frameRateOptions.last { $0 <= maxFps } ?? 60 }

    @MainActor var scrcpyArguments: [String] {
        let fps = effectiveFps
        let rate = quality.baseBitRateMbps * (fps > 60 ? 3 : 2) / 2
        var args = ["--max-fps=\(fps)", "--video-bit-rate=\(rate)M"]
        if let size = quality.maxSize { args.append("--max-size=\(size)") }
        if !audio { args.append("--no-audio") }
        if stayAwake { args.append("--stay-awake") }
        if alwaysOnTop { args.append("--always-on-top") }
        return args
    }
}

enum AppPreferences {
    static var alwaysShowIcon: Bool {
        get { UserDefaults.standard.bool(forKey: #function) }
        set { UserDefaults.standard.set(newValue, forKey: #function) }
    }

    static var welcomeShown: Bool {
        get { UserDefaults.standard.bool(forKey: #function) }
        set { UserDefaults.standard.set(newValue, forKey: #function) }
    }
}
