import Foundation

/// Locates command-line tools. Apps launched from Finder/launchd do not inherit
/// the user's shell PATH, so Homebrew locations are searched explicitly.
enum Tools {
    static var searchDirectories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/opt/local/bin",
            "\(home)/Library/Android/sdk/platform-tools",
            "\(home)/.local/bin",
        ]
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in envPath.split(separator: ":").map(String.init) where !dirs.contains(dir) {
            dirs.append(dir)
        }
        return dirs
    }

    static func find(_ name: String) -> URL? {
        for dir in searchDirectories {
            let path = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static var adb: URL? { find("adb") }
    static var scrcpy: URL? { find("scrcpy") }

    /// Environment for child processes: a PATH that includes Homebrew, and
    /// ADB pointing at the adb we found so scrcpy uses the same server.
    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchDirectories.joined(separator: ":")
        if let adb { env["ADB"] = adb.path }
        return env
    }

    /// Runs a short-lived command off the main thread and returns its stdout.
    static func run(_ executable: URL, _ arguments: [String], completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = childEnvironment()
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            // Read before waiting so a full pipe can't deadlock the child.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8)
            DispatchQueue.main.async { completion(output) }
        }
    }
}
