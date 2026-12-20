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
        // HEVC gives better quality per bit than H.264; the buffer smooths uneven frame arrival.
        let bufferMs = 80
        var args = ["--max-fps=\(fps)", "--video-bit-rate=\(rate)M", "--video-codec=h265", "--video-buffer=\(bufferMs)"]
        if let size = quality.maxSize { args.append("--max-size=\(size)") }
        // Delay audio by the same amount so sound stays in sync with the buffered video.
        args.append(audio ? "--audio-buffer=\(bufferMs)" : "--no-audio")
        if stayAwake { args.append("--stay-awake") }
        if alwaysOnTop { args.append("--always-on-top") }
        return args
    }
}

enum AppPreferences {
    static var captureFolder: URL {
        get {
            if let path = UserDefaults.standard.string(forKey: #function) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return URL.moviesDirectory.appending(path: "Uncomplicated Scrcpy")
        }
        set { UserDefaults.standard.set(newValue.path, forKey: #function) }
    }

    static var autoStreamSerials: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: #function) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: #function) }
    }

    static var alwaysShowIcon: Bool {
        get { UserDefaults.standard.bool(forKey: #function) }
        set { UserDefaults.standard.set(newValue, forKey: #function) }
    }

    static var welcomeShown: Bool {
        get { UserDefaults.standard.bool(forKey: #function) }
        set { UserDefaults.standard.set(newValue, forKey: #function) }
    }
}
