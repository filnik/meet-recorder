import Foundation
import Testing
@testable import MeetRecorderCore

/// The settings the Settings window edits, the pill's marker note and "Non salvare".
struct UserSettingsTests {
    let start = date(2026, 12, 7, 9, 45, 30)

    @Test func `the default title pattern takes Meet windows and not other pages that say meet`() throws {
        let regex = try Regex(Settings.defaultTitlePattern)
        for title in ["Meet - Weekly sync", "Meet – abc-defg-hij - Google Chrome", "Google Meet", "Meet", "abc-defg-hij - meet.google.com"] {
            #expect(title.contains(regex), "\(title)")
        }
        for title in ["Meeting notes – Google Docs", "Inbox - Gmail", "How to meet deadlines - Google Chrome"] {
            #expect(!title.contains(regex), "\(title)")
        }
    }

    @Test func `projects come from the local file and are none while it is missing`() throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let file = dir.appendingPathComponent("MeetRecorder/projects.json")
        #expect(Settings.projects(file: file).isEmpty)
        let mine = [
            NotesProject(name: "helios-product", path: "/p/helios/helios-product", accountConfigDir: "/u/.claude-work"),
            NotesProject(name: "fieldnote-crm", path: "/p/fieldnote-crm", accountConfigDir: nil),
        ]
        try Settings.setProjects(mine, file: file)
        #expect(Settings.projects(file: file) == mine)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        #expect(object[1]["account_config_dir"] is NSNull)
    }

    @Test func `quarantine days default to seven and keep what was set`() throws {
        let defaults = try #require(UserDefaults(suiteName: "meet-recorder-tests-\(UUID().uuidString)"))
        #expect(Settings.quarantineDays(defaults) == 7)
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        #expect(Settings.quarantineDays(defaults) == 3)
    }

    @Test func `the presented screen is recorded unless it was turned off`() throws {
        let defaults = try #require(UserDefaults(suiteName: "meet-recorder-tests-\(UUID().uuidString)"))
        #expect(Settings.recordsPresentedScreen(defaults))
        defaults.set(false, forKey: Settings.recordsPresentedScreenKey)
        #expect(!Settings.recordsPresentedScreen(defaults))
        defaults.set(true, forKey: Settings.recordsPresentedScreenKey)
        #expect(Settings.recordsPresentedScreen(defaults))
    }

    @Test func `the recording start asks by default and keeps automatic once set`() throws {
        let defaults = try #require(UserDefaults(suiteName: "meet-recorder-tests-\(UUID().uuidString)"))
        #expect(Settings.recordingStart(defaults) == .ask)
        defaults.set("automatic", forKey: Settings.recordingStartKey)
        #expect(Settings.recordingStart(defaults) == .automatic)
        defaults.set("other", forKey: Settings.recordingStartKey)
        #expect(Settings.recordingStart(defaults) == .ask)
    }

    @Test func `the note goes to the last marker and an empty note clears it`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"))
        try folder.addMarker(note: nil, at: start.addingTimeInterval(10), start: start)
        try folder.addMarker(note: nil, at: start.addingTimeInterval(20), start: start)
        try folder.noteLastMarker("  rilascio  ")
        var file = try JSON.read(MarkersFile.self, from: folder.markers)
        #expect(file.markers.map(\.note) == [nil, "rilascio"])
        try folder.noteLastMarker("")
        file = try JSON.read(MarkersFile.self, from: folder.markers)
        #expect(file.markers.map(\.note) == [nil, nil])
    }

    @Test func `not saving keeps the video in quarantine for the days set and leaves a saved one alone`() throws {
        let root = try temporaryDirectory()
        defer { cleanup(root) }
        let (folder, _) = try CallFolder.create(root: root, start: start, title: MeetTitle("Meet - Standup"), days: 7)
        try folder.keepInQuarantine(days: 3, now: start)
        var meta = try folder.readMeta()
        #expect(meta.videoState == .quarantine)
        #expect(meta.deleteAfter == start.addingTimeInterval(3 * 86400))
        meta.videoState = .saved
        try folder.write(meta)
        try folder.keepInQuarantine(days: 1, now: start)
        #expect(try folder.readMeta().videoState == .saved)
    }
}
