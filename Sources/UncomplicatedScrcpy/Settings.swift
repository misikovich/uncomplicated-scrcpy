import AppKit

/// User preferences, persisted in UserDefaults and shared by all devices.
struct StreamSettings {
    /// One knob for both resolution and bit rate.
    enum Quality: Int, CaseIterable {
        case low, medium, native

        var title: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .native: return "Native"
            }
        }

        /// Longest side of the video in pixels; nil keeps the phone's resolution.
        var maxSize: Int? {
            switch self {
            case .low: return 1024
            case .medium: return 1600
            case .native: return nil
            }
        }

        /// Bit rate tuned to the pixel count at 60 fps.
        var baseBitRateMbps: Int {
            switch self {
            case .low: return 4
            case .medium: return 8
            case .native: return 16
            }
        }
    }

    var quality: Quality
    var maxFps: Int
    var audio: Bool
    var stayAwake: Bool
    var alwaysOnTop: Bool

    /// Higher frame rates need proportionally more bits to stay sharp.
    var bitRateMbps: Int {
        maxFps > 60 ? quality.baseBitRateMbps * 3 / 2 : quality.baseBitRateMbps
    }

    /// 30 and 60 fps everywhere; 120 only when a connected Mac display can show it.
    @MainActor
    static var frameRateOptions: [Int] {
        let maxRefresh = NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60
        return maxRefresh >= 120 ? [30, 60, 120] : [30, 60]
    }

    private enum Key {
        static let quality = "quality"
        static let maxFps = "maxFps"
        static let audio = "audio"
        static let stayAwake = "stayAwake"
        static let alwaysOnTop = "alwaysOnTop"
        static let retired = ["maxSize", "bitRateMbps", "turnScreenOff"]
    }

    static func load(from defaults: UserDefaults = .standard) -> StreamSettings {
        Key.retired.forEach(defaults.removeObject(forKey:))
        defaults.register(defaults: [
            Key.quality: Quality.native.rawValue,
            Key.maxFps: 60,
            Key.audio: true,
            Key.stayAwake: true,
            Key.alwaysOnTop: false,
        ])
        return StreamSettings(
            quality: Quality(rawValue: defaults.integer(forKey: Key.quality)) ?? .native,
            maxFps: defaults.integer(forKey: Key.maxFps),
            audio: defaults.bool(forKey: Key.audio),
            stayAwake: defaults.bool(forKey: Key.stayAwake),
            alwaysOnTop: defaults.bool(forKey: Key.alwaysOnTop)
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(quality.rawValue, forKey: Key.quality)
        defaults.set(maxFps, forKey: Key.maxFps)
        defaults.set(audio, forKey: Key.audio)
        defaults.set(stayAwake, forKey: Key.stayAwake)
        defaults.set(alwaysOnTop, forKey: Key.alwaysOnTop)
    }

    /// The frame rate actually used: a saved 120 falls back to 60 when the
    /// 120 Hz display is disconnected (the preference itself is kept).
    @MainActor
    var effectiveFps: Int {
        let options = Self.frameRateOptions
        return options.contains(maxFps) ? maxFps : options.filter { $0 < maxFps }.max() ?? 60
    }

    /// Command-line arguments for scrcpy (excluding the device serial).
    @MainActor
    var scrcpyArguments: [String] {
        var effective = self
        effective.maxFps = effectiveFps
        var args = [
            "--max-fps=\(effective.maxFps)",
            "--video-bit-rate=\(effective.bitRateMbps)M",
        ]
        if let maxSize = quality.maxSize { args.append("--max-size=\(maxSize)") }
        if !audio { args.append("--no-audio") }
        if stayAwake { args.append("--stay-awake") }
        if alwaysOnTop { args.append("--always-on-top") }
        return args
    }
}

enum AppPreferences {
    private static let alwaysShowIconKey = "alwaysShowIcon"
    private static let welcomeShownKey = "welcomeShown"

    static var alwaysShowIcon: Bool {
        get { UserDefaults.standard.bool(forKey: alwaysShowIconKey) }
        set { UserDefaults.standard.set(newValue, forKey: alwaysShowIconKey) }
    }

    static var welcomeShown: Bool {
        get { UserDefaults.standard.bool(forKey: welcomeShownKey) }
        set { UserDefaults.standard.set(newValue, forKey: welcomeShownKey) }
    }
}
