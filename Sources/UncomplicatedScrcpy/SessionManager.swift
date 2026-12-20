import AppKit

@MainActor
final class SessionManager {
    struct Session {
        let process: Process
        let deviceName: String
        let startedAt = Date()
        var userStopped = false
        var output = ""
        var restartAfterExit: (() -> Void)?

        mutating func append(_ text: String) {
            output += text
            if output.count > 8000 { output = String(output.suffix(6000)) }
        }
    }

    enum StartError: LocalizedError {
        case scrcpyMissing, launchFailed(String)

        var errorDescription: String? {
            switch self {
            case .scrcpyMissing: "scrcpy is missing. Reinstall Uncomplicated Scrcpy from the DMG."
            case .launchFailed(let message): "Could not start scrcpy: \(message)"
            }
        }
    }

    private(set) var sessions: [String: Session] = [:]
    var onChange: (() -> Void)?
    var onFailure: ((_ deviceName: String, _ log: String) -> Void)?
    func isRunning(_ serial: String) -> Bool { sessions[serial] != nil }
    var hasRunningSessions: Bool { !sessions.isEmpty }

    func start(device: AdbDevice, settings: StreamSettings) throws {
        let serial = device.serial
        guard sessions[serial] == nil else { return }
        guard let scrcpy = Tools.scrcpy else { throw StartError.scrcpyMissing }
        do {
            let captures = CaptureEvents()
            let process = try Tools.launch(
                scrcpy, ["--serial=\(serial)", "--window-title=\(device.displayName)"] + settings.scrcpyArguments,
                cwd: FileManager.default.homeDirectoryForCurrentUser, mergeStderr: true,
                onOutput: { [weak self] pid, data in
                    // A final recording event may arrive after the process exits.
                    for url in captures.consume(data) {
                        CaptureNotifications.shared.saved(url)
                    }
                    if self?.sessions[serial]?.process.processIdentifier == pid {
                        self?.sessions[serial]?.append(String(decoding: data, as: UTF8.self))
                    }
                },
                onExit: { [weak self] pid, status in
                    guard let self, self.sessions[serial]?.process.processIdentifier == pid,
                          let session = self.sessions.removeValue(forKey: serial) else { return }
                    if let restart = session.restartAfterExit { return restart() }
                    self.onChange?()
                    // scrcpy reports startup failure as 1 and device disconnect as 2.
                    if status == 1, !session.userStopped, Date().timeIntervalSince(session.startedAt) < 6 {
                        self.onFailure?(session.deviceName, session.output)
                    }
                }
            )
            sessions[serial] = Session(process: process, deviceName: device.displayName)
            onChange?()
            bringToFront(pid: process.processIdentifier)
        } catch { throw StartError.launchFailed(error.localizedDescription) }
    }

    func stop(_ serial: String) {
        sessions[serial]?.userStopped = true
        sessions[serial]?.process.terminate() // SIGTERM lets scrcpy restore the phone
    }

    func stopAll() { sessions.keys.forEach(stop) }

    func restart(device: AdbDevice, settings: StreamSettings, onError: @escaping (Error) -> Void) {
        sessions[device.serial]?.restartAfterExit = { [weak self] in
            do { try self?.start(device: device, settings: settings) } catch {
                self?.onChange?()
                onError(error)
            }
        }
        stop(device.serial)
    }

    private func bringToFront(pid: pid_t, attempt: Int = 0) {
        guard attempt < 8 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, !app.isActive else { return }
            app.activate(options: [.activateAllWindows])
            self?.bringToFront(pid: pid, attempt: attempt + 1)
        }
    }
}
