import Foundation
import Testing

@testable import macshot

struct MacshotTests {
    @Test func buildsURLSchemeWithSortedParameters() {
        let url = Macshot.url(action: "ocr-translate", parameters: ["target": "id", "empty": ""])
        #expect(url.absoluteString == "macshot://ocr-translate?target=id")
        #expect(Macshot.url(action: "capture").absoluteString == "macshot://capture")
        #expect(Macshot.url(action: "capture", parameters: ["b": "2", "a": "1"]).absoluteString == "macshot://capture?a=1&b=2")
    }

    @Test func checksSupportedExtensions() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "macshot-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appending(path: "a.png")
        let txt = folder.appending(path: "b.txt")
        let mov = folder.appending(path: "c.MOV")
        for url in [png, txt, mov] { try Data().write(to: url) }
        #expect(Macshot.isSupported(png.path))
        #expect(Macshot.isSupported(mov.path))
        #expect(!Macshot.isSupported(txt.path))
        #expect(!Macshot.isSupported(folder.path))
    }

    @Test func parsesHistoryRecordsAndSwiftyDates() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "macshot-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID().uuidString
        try Data().write(to: folder.appending(path: "\(id).png"))
        let record: [String: Any] = [
            "id": id, "fileExtension": "png", "timestamp": 100.0, "lastEditedAt": 200.0,
            "pixelWidth": 120, "pixelHeight": 80, "hasAnnotations": true,
        ]
        let capture = MacshotHistory.record(record, in: folder)
        #expect(capture?.id == id)
        #expect(capture?.width == 120)
        #expect(capture?.hasAnnotations == true)
        #expect(capture?.takenAt == Date(timeIntervalSinceReferenceDate: 100))
        #expect(capture?.imagePath.hasSuffix("\(id).png") == true)
        #expect(MacshotHistory.record(["id": "not-a-uuid"], in: folder) == nil)
        #expect(MacshotHistory.record(["id": id, "fileExtension": "../x"], in: folder) == nil)
    }

    @Test func readsIndexNewestEditFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "macshot-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = UUID().uuidString
        let b = UUID().uuidString
        try Data().write(to: folder.appending(path: "\(a).png"))
        try Data().write(to: folder.appending(path: "\(b).png"))
        let index: [[String: Any]] = [
            ["id": a, "timestamp": 10.0],
            ["id": b, "timestamp": 20.0, "lastEditedAt": 5.0],
        ]
        try JSONSerialization.data(withJSONObject: index).write(to: folder.appending(path: "index.json"))
        let captures = try MacshotHistory.load(directory: folder)
        #expect(captures.map(\.id) == [a, b])
    }
}
