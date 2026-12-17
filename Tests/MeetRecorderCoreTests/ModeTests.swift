import Foundation
import Testing
@testable import MeetRecorderCore

/// Normale and Discreta: the default, the remembered meetings, the eye of the question and the switch while recording.
@MainActor
struct ModeTests {
    let named = MeetTitle("Meet - Orbit Daily")
    let coded = MeetTitle("Meet - abc-defg-hij")

    func freshDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "meet-recorder-modes-\(UUID().uuidString)"))
    }

    @Test func `the mode is Normale by default and keeps what Settings saved`() throws {
        let defaults = try freshDefaults()
        #expect(Settings.recordingMode(defaults) == .normal)
        defaults.set("discreet", forKey: Settings.recordingModeKey)
        #expect(Settings.recordingMode(defaults) == .discreet)
        defaults.set("loud", forKey: Settings.recordingModeKey)
        #expect(Settings.recordingMode(defaults) == .normal)
    }

    @Test func `a meeting starts in the default mode unless it is remembered`() throws {
        let memory = MeetingMemory(defaults: try freshDefaults())
        #expect(ModeChoice.resolve(title: named, defaultMode: .normal, memory: memory) == ModeChoice(.normal, .default))
        #expect(ModeChoice.resolve(title: named, defaultMode: .discreet, memory: memory) == ModeChoice(.discreet, .default))
        memory.remember(named, mode: .discreet)
        #expect(ModeChoice.resolve(title: named, defaultMode: .normal, memory: memory) == ModeChoice(.discreet, .remembered))
        #expect(ModeChoice.resolve(title: coded, defaultMode: .normal, memory: memory) == ModeChoice(.normal, .default))
    }

    @Test func `the eye makes the choice toggled and turning it back restores the preset`() {
        var question = CallQuestion(id: "q", title: named, preset: ModeChoice(.discreet, .remembered))
        #expect(question.mode == .discreet && question.choice == ModeChoice(.discreet, .remembered))
        question.mode = .normal
        #expect(question.choice == ModeChoice(.normal, .toggled))
        question.mode = .discreet
        #expect(question.choice == ModeChoice(.discreet, .remembered))
    }

    @Test func `the key is the code when the title has one and else the normalised name and none for an untitled call`() {
        #expect(MeetingKey(coded)?.label == "abc-defg-hij" && MeetingKey(coded)?.isCode == true)
        #expect(MeetingKey(named)?.label == "Orbit Daily" && MeetingKey(named)?.isCode == false)
        #expect(MeetingKey(MeetTitle("Meet - Orbit Daily (abc-defg-hij)"))?.isCode == true)
        #expect(MeetingKey(MeetTitle("Google Meet")) == nil)
        #expect(MeetingKey.normalise("  Révision   Café\tWeekly ") == "revision cafe weekly")
    }

    @Test func `a name entry matches the same meeting written another way and a code entry matches by code`() throws {
        let memory = MeetingMemory(defaults: try freshDefaults())
        memory.remember(named, mode: .discreet)
        #expect(memory.lookup(MeetTitle("Meet - orbit  daily"))?.mode == .discreet)
        #expect(memory.lookup(MeetTitle("Meet - Weekly")) == nil)
        memory.remember(coded, mode: .normal)
        #expect(memory.lookup(MeetTitle("Meet – abc-defg-hij - Google Chrome"))?.mode == .normal)
        #expect(memory.lookup(MeetTitle("Meet - xyz-abcd-efg")) == nil)
    }

    @Test func `remembering replaces the entry of the meeting and forget and setMode change only that one`() throws {
        let memory = MeetingMemory(defaults: try freshDefaults())
        memory.remember(named, mode: .discreet)
        memory.remember(coded, mode: .discreet)
        memory.remember(MeetTitle("Meet - ORBIT daily"), mode: .normal)
        #expect(memory.all.count == 2)
        #expect(memory.all.first?.name == "ORBIT daily" && memory.all.first?.mode == .normal)
        memory.setMode(id: "code:abc-defg-hij", mode: .normal)
        #expect(memory.lookup(coded)?.mode == .normal)
        memory.forget(id: "code:abc-defg-hij")
        #expect(memory.lookup(coded) == nil && memory.lookup(named) != nil)
        memory.forget(named)
        #expect(memory.all.isEmpty)
        #expect(memory.remember(MeetTitle("Google Meet"), mode: .discreet) == nil && memory.all.isEmpty)
    }

    @Test func `a switch updates a meeting remembered with the mode it leaves and nothing else`() throws {
        let memory = MeetingMemory(defaults: try freshDefaults())
        #expect(!memory.follow(named, from: .normal, to: .discreet))
        memory.remember(named, mode: .normal)
        #expect(memory.follow(named, from: .normal, to: .discreet))
        #expect(memory.lookup(named)?.mode == .discreet)
        #expect(!memory.follow(named, from: .normal, to: .discreet))
        #expect(memory.lookup(named)?.mode == .discreet)
    }

    @Test func `the memory survives a relaunch and unreadable data is an empty list`() throws {
        let defaults = try freshDefaults()
        MeetingMemory(defaults: defaults).remember(coded, mode: .discreet)
        #expect(MeetingMemory(defaults: defaults).lookup(coded)?.mode == .discreet)
        defaults.set(Data("not json".utf8), forKey: Settings.rememberedMeetingsKey)
        #expect(MeetingMemory(defaults: defaults).all.isEmpty)
    }

    @Test func `the question opens in the remembered mode and the eye changes it`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let memory = MeetingMemory(defaults: try freshDefaults())
        let controller = RecordingController(root: dir, log: EventLog(directory: dir), memory: memory)
        let window = CallWindow(id: 1, title: "Meet - Orbit Daily", bundle: "com.google.Chrome", matches: true)
        await controller.handle(.ask(window))
        #expect(controller.question?.choice == ModeChoice(.normal, .default))
        memory.remember(named, mode: .discreet)
        await controller.handle(.ask(window))
        #expect(controller.question?.choice == ModeChoice(.discreet, .remembered))
        controller.setQuestionMode(.normal)
        #expect(controller.question?.choice == ModeChoice(.normal, .toggled))
    }

    @Test func `an automatic start takes the remembered mode and else the default`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let memory = MeetingMemory(defaults: try freshDefaults())
        let controller = RecordingController(root: dir, log: EventLog(directory: dir), memory: memory)
        controller.defaultMode = .discreet
        await controller.handle(.start(CallWindow(id: 1, title: "Meet - Weekly", bundle: "com.google.Chrome", matches: true)))
        #expect(controller.mode == .discreet)
        memory.remember(named, mode: .normal)
        await controller.handle(.start(CallWindow(id: 1, title: "Meet - Orbit Daily", bundle: "com.google.Chrome", matches: true)))
        #expect(controller.mode == .normal)
    }

    @Test func `while recording the switch is logged and remembering follows the checkbox`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let memory = MeetingMemory(defaults: try freshDefaults())
        let controller = RecordingController(root: dir, log: EventLog(directory: dir), memory: memory)
        #expect(controller.rememberState == nil)
        controller.callStarted(title: named, at: Date())
        #expect(controller.rememberState?.checked == false && controller.rememberState?.key.label == "Orbit Daily")
        controller.setRemembered(true)
        #expect(memory.lookup(named)?.mode == .normal && controller.rememberState?.checked == true)
        controller.setMode(.discreet, via: "hotkey")
        #expect(memory.lookup(named)?.mode == .discreet && controller.rememberState?.checked == true)
        controller.setRemembered(false)
        #expect(memory.lookup(named) == nil && controller.rememberState?.checked == false)
        controller.setMode(.normal, via: "switch")
        #expect(memory.lookup(named) == nil)
        let log = try String(contentsOf: try #require(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "jsonl" }), encoding: .utf8)
        let events = log.split(separator: "\n").compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        }
        #expect(events.compactMap { $0["ev"] as? String } == [
            "remember_set", "mode_switched", "remember_set", "remember_forgotten", "mode_switched",
        ])
        #expect(events[1]["via"] as? String == "hotkey" && events[1]["to"] as? String == "discreet")
        #expect(events[2]["via"] as? String == "follow" && events[2]["key"] as? String == "name")
    }

    @Test func `an untitled call cannot be remembered`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let memory = MeetingMemory(defaults: try freshDefaults())
        let controller = RecordingController(root: dir, log: EventLog(directory: dir), memory: memory)
        controller.callStarted(title: MeetTitle("Google Meet"), at: Date())
        #expect(controller.rememberState == nil)
        controller.setRemembered(true)
        #expect(memory.all.isEmpty)
    }
}
