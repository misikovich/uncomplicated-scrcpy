import AppKit

/// Runs one scrcpy process per device and tracks its lifetime.
@MainActor
final class SessionManager {
    final class Session {
        let process: Process
        let deviceName: String
        let startedAt = Date()
        var userStopped = false
        var output = ""
        var restartAfterExit: (() -> Void)?

        init(process: Process, deviceName: String) {
            self.process = process
            self.deviceName = deviceName
        }

        func append(_ text: String) {
            output += text
            if output.count > 8000 { output = String(output.suffix(6000)) }
        }
    }

    enum StartError: LocalizedError {
        case scrcpyMissing
        case launchFailed(String)

        var errorDescription: String? {
            switch self {
            case .scrcpyMissing:
                return "scrcpy is not installed. Install it with Homebrew:\n\nbrew install scrcpy"
            case .launchFailed(let message):
                return "Could not start scrcpy: \(message)"
            }
        }
    }

    private(set) var sessions: [String: Session] = [:]
    var onChange: (() -> Void)?
    /// Called when scrcpy exits with an error shortly after starting.
    var onFailure: ((_ deviceName: String, _ log: String) -> Void)?

    func isRunning(_ serial: String) -> Bool { sessions[serial] != nil }
    var hasRunningSessions: Bool { !sessions.isEmpty }

    func start(device: AdbDevice, settings: StreamSettings) throws {
        guard sessions[device.serial] == nil else { return }
        guard let scrcpy = Tools.scrcpy else { throw StartError.scrcpyMissing }

        let process = Process()
        process.executableURL = scrcpy
        process.arguments = ["--serial=\(device.serial)", "--window-title=\(device.displayName)"]
            + settings.scrcpyArguments
        process.environment = Tools.childEnvironment()
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        let session = Session(process: process, deviceName: device.displayName)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { session.append(text) }
        }

        let serial = device.serial
        process.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            DispatchQueue.main.async {
                guard let self else { return }
                self.sessions[serial] = nil
                if let restart = session.restartAfterExit {
                    restart()
                    return
                }
                self.onChange?()
                // A failure right after launch is a real error (bad option,
                // encoder problem...). Later exits are usually the cable being
                // unplugged or the window being closed, which need no alert.
                let quickFailure = Date().timeIntervalSince(session.startedAt) < 6
                if status != 0, !session.userStopped, quickFailure {
                    self.onFailure?(session.deviceName, session.output)
                }
            }
        }

        do {
            try process.run()
        } catch {
            throw StartError.launchFailed(error.localizedDescription)
        }
        sessions[serial] = session
        onChange?()
        bringToFront(pid: process.processIdentifier)
    }

    func stop(_ serial: String) {
        guard let session = sessions[serial] else { return }
        session.userStopped = true
        session.process.terminate() // SIGTERM: scrcpy cleans up and restores the phone
    }

    func stopAll() {
        for serial in sessions.keys { stop(serial) }
    }

    /// Stops the running session and starts a new one with new settings once
    /// the old process has fully exited (scrcpy holds the device's encoder).
    func restart(device: AdbDevice, settings: StreamSettings, onError: @escaping (Error) -> Void) {
        guard let session = sessions[device.serial] else { return }
        session.restartAfterExit = { [weak self] in
            do {
                try self?.start(device: device, settings: settings)
            } catch {
                self?.onChange?()
                onError(error)
            }
        }
        stop(device.serial)
    }

    /// scrcpy's SDL window is created by a separate process that doesn't
    /// always come to the front, so nudge it once its window exists.
    private func bringToFront(pid: pid_t, attempt: Int = 0) {
        guard attempt < 8 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
            if app.isActive { return }
            app.activate(options: [.activateAllWindows])
            self?.bringToFront(pid: pid, attempt: attempt + 1)
        }
    }
}
