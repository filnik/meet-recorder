import Foundation
import Testing
@testable import MeetRecorderCore

/// The 7-day sweep, run with a fake "now".
struct RetentionTests {
    let now = date(2026, 12, 15, 12, 0)

    func makeCall(_ root: URL, daysAgo: Double, title: String) throws -> CallFolder {
        let (folder, _) = try CallFolder.create(root: root, start: now.addingTimeInterval(-daysAgo * 86400), title: MeetTitle("Meet - \(title)"))
        try Data("mp4".utf8).write(to: folder.video)
        return folder
    }

    @Test func `deletes folders of calls older than seven days and keeps the newer ones`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let old = try makeCall(root, daysAgo: 8, title: "Old")
        let recent = try makeCall(root, daysAgo: 6, title: "Recent")
        let report = Retention(root: root).sweep(now: now)
        #expect(report.deleted == [old.url.lastPathComponent])
        #expect(!FileManager.default.fileExists(atPath: old.url.path))
        #expect(FileManager.default.fileExists(atPath: recent.video.path))
    }

    @Test func `deletes at the delete_after date of meta whatever the current days say`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let extended = try makeCall(root, daysAgo: 8, title: "Extended")
        try extended.keepInQuarantine(days: 30, now: now.addingTimeInterval(-10 * 86400))
        let shortened = try makeCall(root, daysAgo: 3, title: "Shortened")
        try shortened.keepInQuarantine(days: 2, now: now.addingTimeInterval(-10 * 86400))
        let report = Retention(root: root, days: 7).sweep(now: now)
        #expect(FileManager.default.fileExists(atPath: extended.url.path))
        #expect(report.deleted == [shortened.url.lastPathComponent])
    }

    @Test func `a folder without meta is dated by its name`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let orphan = root.appendingPathComponent("2026-12-01 0900 Orphan")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        let unknown = root.appendingPathComponent("Something else")
        try FileManager.default.createDirectory(at: unknown, withIntermediateDirectories: true)
        Retention(root: root).sweep(now: now)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: unknown.path))
    }

    @Test func `never touches a saved video and keeps an old folder that holds one`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let elsewhere = try makeCall(root, daysAgo: 9, title: "Saved elsewhere")
        let outside = root.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString)/kept.mp4")
        defer { cleanup(outside.deletingLastPathComponent()) }
        try elsewhere.saveVideo(to: outside)
        let inside = try makeCall(root, daysAgo: 9, title: "Saved inside")
        try inside.saveVideo(to: inside.url.appendingPathComponent("keep/call.mp4"))

        let report = Retention(root: root).sweep(now: now)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(!FileManager.default.fileExists(atPath: elsewhere.url.path))
        #expect(report.keptForSavedVideo == [inside.url.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: inside.url.appendingPathComponent("keep/call.mp4").path))
    }

    @Test func `skips the folder being recorded and removes a latest link left dangling`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let active = try makeCall(root, daysAgo: 10, title: "Active")
        let old = try makeCall(root, daysAgo: 10, title: "Old")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("latest").path) == old.url.lastPathComponent)
        Retention(root: root).sweep(now: now, active: active.url)
        #expect(FileManager.default.fileExists(atPath: active.url.path))
        #expect(!FileManager.default.fileExists(atPath: old.url.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("latest").path)) == nil)
    }

    @Test func `old daily logs go and recent ones stay`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let logs = root.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        for name in ["2026-12-01.jsonl", "2026-12-14.jsonl"] {
            try Data().write(to: logs.appendingPathComponent(name))
        }
        Retention(root: root.appendingPathComponent("calls"), logDirectory: logs).sweep(now: now)
        #expect(!FileManager.default.fileExists(atPath: logs.appendingPathComponent("2026-12-01.jsonl").path))
        #expect(FileManager.default.fileExists(atPath: logs.appendingPathComponent("2026-12-14.jsonl").path))
    }
}
