import Foundation

struct AdbDevice: Equatable {
    enum State: String {
        case device, unauthorized, offline, authorizing, connecting
        case other
    }

    let serial: String
    let state: State
    let model: String?
    let isUSB: Bool

    /// Filled in asynchronously via `adb shell` once the device is authorized.
    var friendlyName: String?
    /// Native display size in pixels (portrait orientation as reported by `wm size`).
    var displaySize: (width: Int, height: Int)?

    var displayName: String {
        if let friendlyName, !friendlyName.isEmpty { return friendlyName }
        if let model { return model.replacingOccurrences(of: "_", with: " ") }
        return serial
    }

    static func == (lhs: AdbDevice, rhs: AdbDevice) -> Bool {
        lhs.serial == rhs.serial && lhs.state == rhs.state && lhs.model == rhs.model
            && lhs.isUSB == rhs.isUSB && lhs.friendlyName == rhs.friendlyName
            && lhs.displaySize?.width == rhs.displaySize?.width
            && lhs.displaySize?.height == rhs.displaySize?.height
    }
}

/// Watches adb for devices being attached/detached using `adb track-devices -l`,
/// which pushes a fresh device list every time something changes. The process
/// is relaunched automatically if it exits (e.g. the adb server was killed).
@MainActor
final class DeviceMonitor {
    private(set) var devices: [AdbDevice] = []
    var onChange: (([AdbDevice]) -> Void)?

    private var process: Process?
    private var buffer = Data()
    private var stopped = false
    /// Details fetched with `adb shell`, cached per serial for the session.
    private var details: [String: (name: String?, size: (Int, Int)?)] = [:]
    private var pendingDetails: Set<String> = []

    func start() {
        stopped = false
        launch()
    }

    func stop() {
        stopped = true
        process?.terminate()
        process = nil
    }

    private func launch() {
        guard !stopped else { return }
        guard let adb = Tools.adb else {
            // adb not installed yet — keep checking so installing it "just works".
            scheduleRelaunch(after: 5)
            return
        }

        let process = Process()
        process.executableURL = adb
        process.arguments = ["track-devices", "-l"]
        process.environment = Tools.childEnvironment()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async { self?.consume(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                self.buffer.removeAll()
                self.update([])
                self.scheduleRelaunch(after: 2)
            }
        }

        do {
            try process.run()
            self.process = process
        } catch {
            scheduleRelaunch(after: 5)
        }
    }

    private func scheduleRelaunch(after seconds: Double) {
        guard !stopped else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.process == nil else { return }
            self.launch()
        }
    }

    /// The adb wire format is a 4-hex-digit length prefix followed by that many
    /// bytes of payload, repeated for every update.
    private func consume(_ data: Data) {
        buffer.append(data)
        while buffer.count >= 4 {
            guard let header = String(data: buffer.prefix(4), encoding: .ascii),
                  let length = Int(header, radix: 16) else {
                buffer.removeAll() // corrupted stream; wait for the next update
                return
            }
            guard buffer.count >= 4 + length else { return }
            let payload = buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)
            buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + 4 + length)
            parse(String(decoding: payload, as: UTF8.self))
        }
    }

    private func parse(_ text: String) {
        var parsed: [AdbDevice] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }
            var props: [String: String] = [:]
            var isUSB = false
            for token in tokens.dropFirst(2) {
                if token.hasPrefix("usb:") { isUSB = true }
                if let colon = token.firstIndex(of: ":") {
                    props[String(token[..<colon])] = String(token[token.index(after: colon)...])
                }
            }
            let serial = tokens[0]
            var device = AdbDevice(
                serial: serial,
                state: AdbDevice.State(rawValue: tokens[1]) ?? .other,
                model: props["model"],
                isUSB: isUSB
            )
            if let cached = details[serial] {
                device.friendlyName = cached.name
                device.displaySize = cached.size.map { (width: $0.0, height: $0.1) }
            }
            parsed.append(device)
        }
        update(parsed)
        for device in parsed where device.state == .device {
            fetchDetailsIfNeeded(device.serial)
        }
    }

    private func update(_ newDevices: [AdbDevice]) {
        guard newDevices != devices else { return }
        devices = newDevices
        onChange?(newDevices)
    }

    /// Asks the phone for its user-visible name (e.g. "Galaxy S25") and screen size.
    private func fetchDetailsIfNeeded(_ serial: String) {
        guard details[serial] == nil, !pendingDetails.contains(serial), let adb = Tools.adb else { return }
        pendingDetails.insert(serial)
        let script = "settings get global device_name; wm size"
        Tools.run(adb, ["-s", serial, "shell", script]) { [weak self] output in
            guard let self else { return }
            self.pendingDetails.remove(serial)
            guard let output else { return }
            let info = Self.parseDetails(output)
            self.details[serial] = info
            let updated = self.devices.map { device -> AdbDevice in
                guard device.serial == serial else { return device }
                var copy = device
                copy.friendlyName = info.name
                copy.displaySize = info.size.map { (width: $0.0, height: $0.1) }
                return copy
            }
            self.update(updated)
        }
    }

    nonisolated static func parseDetails(_ output: String) -> (name: String?, size: (Int, Int)?) {
        var name: String?
        var physical: (Int, Int)?
        var override: (Int, Int)?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Physical size:") {
                physical = parseSize(line)
            } else if line.hasPrefix("Override size:") {
                override = parseSize(line)
            } else if name == nil, !line.isEmpty, line != "null", !line.contains("size:") {
                name = line
            }
        }
        return (name, override ?? physical)
    }

    nonisolated private static func parseSize(_ line: String) -> (Int, Int)? {
        guard let value = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) else { return nil }
        let parts = value.split(separator: "x").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
}
