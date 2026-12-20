import AppKit
import UserNotifications

// Each mirror has its own pipe. A read can contain partial or multiple lines.
final class CaptureEvents {
    private var pending = Data()
    private let prefix = Data("USCRCPY_CAPTURE ".utf8)

    func consume(_ data: Data) -> [URL] {
        pending.append(data)
        var files: [URL] = []
        while let end = pending.firstIndex(of: 10) {
            let line = pending[..<end]
            defer { pending.removeSubrange(...end) }
            guard line.starts(with: prefix),
                  let url = URL(string: String(decoding: line.dropFirst(prefix.count), as: UTF8.self)),
                  url.isFileURL, ["png", "mp4"].contains(url.pathExtension),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            files.append(url)
        }
        if pending.count > 16384 { pending.removeAll() }
        return files
    }
}

final class CaptureNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CaptureNotifications()

    func register() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    func saved(_ url: URL) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        Task {
            do {
                guard try await center.requestAuthorization(options: [.alert]) else { return }
                let content = UNMutableNotificationContent()
                content.title = url.pathExtension == "png" ? "Screenshot Saved" : "Recording Saved"
                content.body = url.lastPathComponent
                content.userInfo = ["capturePath": url.path]
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString,
                                                           content: content, trigger: nil))
            } catch {
                NSLog("Could not post capture notification: %@", error.localizedDescription)
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let path = response.notification.request.content.userInfo["capturePath"] as? String else { return }
        await MainActor.run {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }
}
