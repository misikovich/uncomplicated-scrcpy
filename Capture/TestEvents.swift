import Foundation

@main
struct TestEvents {
    static func main() throws {
        let log = FileHandle.standardInput.readDataToEndOfFile()
        let files = try FileManager.default.contentsOfDirectory(atPath: ".")
            .filter { $0.hasSuffix(".png") || $0.hasSuffix(".mp4") }
        let expected = files.map { URL(fileURLWithPath: $0).standardizedFileURL.path }.sorted()
        precondition(expected.count == 2)
        for size in [1, log.count + 1] {
            let events = CaptureEvents()
            var saved = [String]()
            for start in stride(from: 0, to: log.count, by: size) {
                let chunk = log.subdata(in: start..<min(start + size, log.count))
                saved += events.consume(chunk).map { $0.standardizedFileURL.path }
            }
            precondition(saved.sorted() == expected)
            precondition(events.consume(Data("USCRCPY_CAPTURE file:///missing.png\n".utf8)).isEmpty)
        }
    }
}
