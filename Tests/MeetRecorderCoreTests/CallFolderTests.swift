import Foundation
import Testing
@testable import MeetRecorderCore

/// Folder naming, the files of docs/contracts.md and "Salva…".
struct CallFolderTests {
    let start = date(2026, 12, 7, 9, 45, 30)

    @Test func `the name carries the start time and the Meet title with slash and colon made dashes`() {
        let name = CallFolder.name(start: start, title: MeetTitle("Meet - Sprint 12/13: review"))
        #expect(name == "2026-12-07 0945 Sprint 12-13- review")
    }

    @Test func folderNameReplacesGlobCharacters() {
        let name = CallFolder.name(start: start, title: MeetTitle("Meet - [Mobile] Weekly*? {1}"))
        #expect(name == "2026-12-07 0945 -Mobile- Weekly-- -1-")
    }

    @Test func `the name falls back to the meeting code and then to Meet`() {
        #expect(CallFolder.name(start: start, title: MeetTitle("Meet - abc-defg-hij")) == "2026-12-07 0945 abc-defg-hij")
        #expect(CallFolder.name(start: start, title: MeetTitle("Google Meet")) == "2026-12-07 0945 Meet")
    }

    @Test func `the Meet title gives the name and the code and drops the Chrome suffix`() {
        let named = MeetTitle("Meet – Weekly sync - Google Chrome - Lavoro")
        #expect(named.name == "Weekly sync")
        #expect(named.code == nil)
        let coded = MeetTitle("Meet - xyz-abcd-efg")
        #expect(coded.name == nil)
        #expect(coded.code == "xyz-abcd-efg")
    }

    @Test func `creating a folder writes meta and points latest at it and a taken name gets a number`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (first, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        let (second, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        #expect(first.url.lastPathComponent == "2026-12-07 0945 Standup")
        #expect(second.url.lastPathComponent == "2026-12-07 0945 Standup (2)")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("latest").path) == "2026-12-07 0945 Standup (2)")
        #expect(FileManager.default.fileExists(atPath: first.meta.path))
    }

    @Test func `meta json has exactly the keys of the contract with nulls written out`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - abc-defg-hij"))
        let json = try jsonObject(folder.meta)
        let keys: Set<String> = [
            "version", "title", "meet_code", "start", "end", "duration_s", "video", "video_state", "delete_after", "not_visible",
            "interrupted_at_s", "video_declined", "modes", "presented",
        ]
        #expect(Set(json.keys) == keys)
        #expect((json["presented"] as? [Any])?.isEmpty == true)
        #expect(json["modes"] as? [[String: AnyHashable]] == [["mode": "normal", "start_s": 0]])
        #expect(json["version"] as? Int == 1)
        #expect(json["title"] is NSNull)
        #expect(json["meet_code"] as? String == "abc-defg-hij")
        #expect(json["end"] is NSNull)
        #expect(json["interrupted_at_s"] is NSNull)
        #expect(json["video_state"] as? String == "quarantine")
        #expect(json["video"] as? String == folder.video.path)
        let meta = try folder.readMeta()
        #expect(abs(meta.deleteAfter.timeIntervalSince(start) - 7 * 86400) < 1)
    }

    @Test func `a discreet call starts its modes in Discreta and an old meta without modes reads none`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, meta) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"), mode: .discreet)
        #expect(meta.modes == [CallMeta.ModeSpan(mode: .discreet, startS: 0)])
        var json = try jsonObject(folder.meta)
        json.removeValue(forKey: "modes")
        try JSONSerialization.data(withJSONObject: json).write(to: folder.meta)
        #expect(try folder.readMeta().modes.isEmpty)
    }

    @Test func `the presented stretches are written to meta and an old meta without them reads none`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        var (folder, meta) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        meta.presented = [.init(startS: 49.5, endS: 920)]
        try folder.write(meta)
        var json = try jsonObject(folder.meta)
        #expect(json["presented"] as? [[String: Double]] == [["start_s": 49.5, "end_s": 920]])
        #expect(try folder.readMeta().presented == meta.presented)
        json.removeValue(forKey: "presented")
        try JSONSerialization.data(withJSONObject: json).write(to: folder.meta)
        #expect(try folder.readMeta().presented.isEmpty)
    }

    @Test func `the speaker that Chrome adds while the tab plays audio is not part of the name`() {
        #expect(MeetTitle("Meet - Standup 🔊").name == "Standup")
        #expect(MeetTitle("Meet - Standup 🔊 - Google Chrome").name == "Standup")
        #expect(MeetTitle("Google Meet 🔊").name == nil)
    }

    @Test func `mode spans count from the start and drop repeats and switches undone at once`() {
        let spans = CallMeta.spans([
            (.normal, start.addingTimeInterval(-3)), (.discreet, start.addingTimeInterval(62.04)),
            (.discreet, start.addingTimeInterval(70)), (.normal, start.addingTimeInterval(130)),
            (.discreet, start.addingTimeInterval(130.02)),
        ], start: start)
        #expect(spans == [
            CallMeta.ModeSpan(mode: .normal, startS: 0), CallMeta.ModeSpan(mode: .discreet, startS: 62),
        ])
    }

    @Test func `markers json holds a version and markers with time and note`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try folder.addMarker(note: "  decisione sul prezzo ", at: start.addingTimeInterval(65.04), start: start)
        try folder.addMarker(note: nil, at: start.addingTimeInterval(120), start: start)
        let json = try jsonObject(folder.markers)
        #expect(Set(json.keys) == ["version", "markers"])
        let markers = json["markers"] as? [[String: Any]] ?? []
        #expect(markers.count == 2)
        #expect(markers[0]["t_s"] as? Double == 65.0)
        #expect(markers[0]["note"] as? String == "decisione sul prezzo")
        #expect(markers[1]["note"] is NSNull)
    }

    @Test func `saving moves the video and records it as saved`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try Data("mp4".utf8).write(to: folder.video)
        let destination = root.appendingPathComponent("saved/standup.mp4")
        try folder.saveVideo(to: destination)
        let meta = try folder.readMeta()
        #expect(!FileManager.default.fileExists(atPath: folder.video.path))
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(meta.videoState == .saved)
        #expect(meta.video == destination.path)
    }

    @Test func `not saving is remembered in meta and an old meta without the key reads as not declined`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try folder.keepInQuarantine(days: 3, now: start)
        #expect(try !folder.readMeta().videoDeclined)
        try folder.keepInQuarantine(days: 3, declined: true, now: start)
        #expect(try folder.readMeta().videoDeclined)
        var json = try jsonObject(folder.meta)
        json["video_declined"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: folder.meta)
        #expect(try !folder.readMeta().videoDeclined)
        try folder.keepInQuarantine(days: 3, declined: true, now: start)
        try Data("mp4".utf8).write(to: folder.video)
        try folder.saveVideo(to: root.appendingPathComponent("saved/standup.mp4"))
        #expect(try !folder.readMeta().videoDeclined)
    }

    @Test func `a saved video can move again and come back to quarantine with the usual date`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try Data("mp4".utf8).write(to: folder.video)
        let first = root.appendingPathComponent("a/standup.mp4")
        let second = root.appendingPathComponent("b/standup.mp4")
        try folder.saveVideo(to: first)
        try folder.saveVideo(to: second)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try folder.readMeta().video == second.path)

        let now = start.addingTimeInterval(86400)
        try folder.restoreVideo(days: 3, now: now)
        var meta = try folder.readMeta()
        #expect(FileManager.default.fileExists(atPath: folder.video.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(meta.videoState == .quarantine && meta.videoDeclined && meta.video == folder.video.path)
        #expect(meta.deleteAfter == start.addingTimeInterval(3 * 86400))

        try folder.saveVideo(to: first)
        #expect(try !folder.readMeta().videoDeclined)
        // A call older than its quarantine does not lose the video at the next sweep.
        let late = start.addingTimeInterval(10 * 86400)
        try folder.restoreVideo(days: 3, now: late)
        meta = try folder.readMeta()
        #expect(meta.deleteAfter == late.addingTimeInterval(86400))
    }

    @Test func `not saving never sets a delete date sooner than a day from now`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"), days: 7)
        let late = start.addingTimeInterval(10 * 86400)
        try folder.keepInQuarantine(days: 3, declined: true, now: late)
        #expect(try folder.readMeta().deleteAfter == late.addingTimeInterval(86400))
    }

    @Test func `saving onto the same file spelled with another case keeps it`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try Data("mp4".utf8).write(to: folder.video)
        let respelled = folder.url.appendingPathComponent("CALL.MP4")
        // Case-sensitive volumes have no such second spelling.
        guard FileManager.default.fileExists(atPath: respelled.path) else { return }
        try folder.saveVideo(to: respelled)
        #expect(try Data(contentsOf: folder.video) == Data("mp4".utf8))
        #expect(try folder.readMeta().videoState == .saved)
        try folder.restoreVideo(days: 3, now: start)
        #expect(try Data(contentsOf: folder.video) == Data("mp4".utf8))
    }

    @Test func `a save over an existing file replaces it and a failed save leaves both files as they were`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try Data("new".utf8).write(to: folder.video)
        let destination = root.appendingPathComponent("saved/standup.mp4")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: destination)
        try folder.saveVideo(to: destination)
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
        #expect(!FileManager.default.fileExists(atPath: folder.video.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path) == ["standup.mp4"])

        // The folder of the destination cannot take a new file: the video and the file there stay.
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let kept = locked.appendingPathComponent("standup.mp4")
        try Data("kept".utf8).write(to: kept)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        #expect(throws: (any Error).self) { try folder.saveVideo(to: kept) }
        #expect(try Data(contentsOf: kept) == Data("kept".utf8))
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
        #expect(try folder.readMeta().video == destination.path)
    }

    @Test func `discarding removes the folder and the latest link to it`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try folder.discard(root: root)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("latest").path)) == nil)
    }
}
