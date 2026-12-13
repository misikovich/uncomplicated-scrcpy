import Foundation

struct AdbDevice: Equatable {
    enum State: String { case device, unauthorized, offline, authorizing, connecting, other }

    let serial: String
    let state: State
    let model: String?
    let isUSB: Bool
    var friendlyName: String?
    var displaySize: (width: Int, height: Int)?

    var displayName: String {
        friendlyName.flatMap { $0.isEmpty ? nil : $0 } ?? model?.replacingOccurrences(of: "_", with: " ") ?? serial
    }

    static func == (lhs: AdbDevice, rhs: AdbDevice) -> Bool {
        lhs.serial == rhs.serial && lhs.state == rhs.state && lhs.model == rhs.model
            && lhs.isUSB == rhs.isUSB && lhs.friendlyName == rhs.friendlyName
            && lhs.displaySize?.width == rhs.displaySize?.width
            && lhs.displaySize?.height == rhs.displaySize?.height
    }
}

@MainActor
final class DeviceMonitor {
    private(set) var devices: [AdbDevice] = []
    var onChange: (([AdbDevice]) -> Void)?
    var onReady: ((AdbDevice) -> Void)?

    private var process: Process?
    private var buffer = Data()
    private var stopped = false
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
        buffer.removeAll()
    }

    private func launch() {
        guard !stopped, process == nil else { return }
        guard let adb = Tools.adb, let proc = try? Tools.launch(
            adb, ["track-devices", "-l"],
            onOutput: { [weak self] pid, data in
                if self?.process?.processIdentifier == pid { self?.consume(data) }
            },
            onExit: { [weak self] pid, _ in
                guard let self, self.process?.processIdentifier == pid else { return }
                self.process = nil
                self.buffer.removeAll()
                self.update([])
                self.scheduleRelaunch(after: 2)
            }
        ) else { return scheduleRelaunch(after: 5) }
        process = proc
    }

    private func scheduleRelaunch(after seconds: Double) {
        if !stopped { DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.launch() } }
    }

    // Parses adb's 4-hex-digit length-prefixed payload frames.
    private func consume(_ data: Data) {
        buffer.append(data)
        while buffer.count >= 4 {
            guard let header = String(data: buffer.prefix(4), encoding: .ascii),
                  let length = Int(header, radix: 16), length >= 0 else { return buffer.removeAll() }
            guard buffer.count >= 4 + length else { return }
            let payload = buffer.dropFirst(4).prefix(length)
            buffer.removeFirst(4 + length)
            parse(String(decoding: payload, as: UTF8.self))
        }
    }

    private func parse(_ text: String) {
        let parsed: [AdbDevice] = text.split(whereSeparator: \.isNewline).compactMap { line in
            let tokens = line.split(whereSeparator: \.isWhitespace)
            guard tokens.count >= 2 else { return nil }
            let extras = tokens.dropFirst(2)
            return AdbDevice(
                serial: String(tokens[0]), state: .init(rawValue: String(tokens[1])) ?? .other,
                model: extras.last { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) },
                isUSB: extras.contains { $0.hasPrefix("usb:") }
            )
        }
        update(parsed)
        for device in parsed where device.state == .device { fetchDetailsIfNeeded(device.serial) }
    }

    private func update(_ list: [AdbDevice]) {
        var next = list
        for i in next.indices {
            if let info = details[next[i].serial] { (next[i].friendlyName, next[i].displaySize) = info }
        }
        guard next != devices else { return }
        let previouslyReady = Set(devices.filter { $0.state == .device }.map(\.serial))
        devices = next
        onChange?(next)
        for device in next where device.state == .device && !previouslyReady.contains(device.serial) {
            onReady?(device)
        }
    }

    private func fetchDetailsIfNeeded(_ serial: String) {
        guard details[serial] == nil, let adb = Tools.adb, pendingDetails.insert(serial).inserted else { return }
        Tools.run(adb, ["-s", serial, "shell", "settings get global device_name; wm size"]) { [weak self] output in
            guard let self else { return }
            self.pendingDetails.remove(serial)
            guard let output else { return }
            self.details[serial] = Self.parseDetails(output)
            self.update(self.devices)
        }
    }

    nonisolated static func parseDetails(_ output: String) -> (name: String?, size: (Int, Int)?) {
        var name: String?, physical: (Int, Int)?, override: (Int, Int)?
        for line in output.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("Physical size:") || line.hasPrefix("Override size:") {
                let parts = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces)
                    .split(separator: "x").compactMap { Int($0) } ?? []
                let size = parts.count == 2 ? (parts[0], parts[1]) : nil
                if line.hasPrefix("Override") { override = size } else { physical = size }
            } else if name == nil, !line.isEmpty, line != "null", !line.contains("size:") {
                name = line
            }
        }
        return (name, override ?? physical)
    }
}
