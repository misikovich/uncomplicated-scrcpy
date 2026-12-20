import Foundation

enum Tools {
    static var searchDirectories: [String] {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return [Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path]
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var seen = Set<String>()
        return (["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
                 "\(home)/Library/Android/sdk/platform-tools", "\(home)/.local/bin"]
                + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init))
            .filter { seen.insert($0).inserted }
    }

    static func find(_ name: String) -> URL? {
        searchDirectories.lazy.map { ($0 as NSString).appendingPathComponent(name) }
            .first(where: FileManager.default.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    static var adb: URL? { find("adb") }
    static var scrcpy: URL? { find("scrcpy") }

    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchDirectories.joined(separator: ":")
        if let server = Bundle.main.url(forResource: "scrcpy-server", withExtension: nil) {
            env["SCRCPY_SERVER_PATH"] = server.path
        }
        if let adb { env["ADB"] = adb.path }
        if let scrcpyIconDirectory { env["SCRCPY_ICON_DIR"] = scrcpyIconDirectory }
        return env
    }

    /// The bundled session icons (built by scripts/build-app.sh); nil when running unbundled.
    static let scrcpyIconDirectory: String? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("ScrcpyIcons").path,
              FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("scrcpy.png"))
        else { return nil }
        return dir
    }()

    static func launch(
        _ executable: URL, _ arguments: [String], cwd: URL? = nil, mergeStderr: Bool = false,
        onOutput: @escaping @MainActor @Sendable (pid_t, Data) -> Void,
        onExit: @escaping @MainActor @Sendable (pid_t, Int32) -> Void
    ) throws -> Process {
        let (process, pipe) = makeProcess(executable, arguments, cwd: cwd, mergeStderr: mergeStderr)
        // Retain the process until EOF so final capture events survive termination.
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            else {
                let pid = process.processIdentifier
                onMain { onOutput(pid, data) }
            }
        }
        process.terminationHandler = { proc in
            let (pid, status) = (proc.processIdentifier, proc.terminationStatus)
            proc.terminationHandler = nil
            onMain { onExit(pid, status) }
        }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            throw error
        }
        return process
    }

    static func run(_ executable: URL, _ arguments: [String],
                    completion: @escaping @MainActor @Sendable (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let (process, pipe) = makeProcess(executable, arguments)
            guard (try? process.run()) != nil else { return onMain { completion(nil) } }
            let data = pipe.fileHandleForReading.readDataToEndOfFile() // drain before wait to prevent deadlock
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8)
            onMain { completion(output) }
        }
    }

    private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
    }

    private static func makeProcess(_ executable: URL, _ arguments: [String],
                                    cwd: URL? = nil, mergeStderr: Bool = false) -> (Process, Pipe) {
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = childEnvironment()
        if let cwd { process.currentDirectoryURL = cwd }
        process.standardOutput = pipe
        process.standardError = mergeStderr ? pipe : FileHandle.nullDevice
        return (process, pipe)
    }
}
