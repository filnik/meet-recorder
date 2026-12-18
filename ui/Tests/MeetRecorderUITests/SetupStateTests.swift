import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MeetRecorderUI

struct SetupStateTests {
    @Test func completeOrder() {
        let expected: [SetupStep] = [.screen, .microphone, .notifications, .tools, .projects, .preferences]
        var state = SetupState()
        #expect(state.steps == expected)
        for (index, step) in expected.enumerated() {
            #expect(state.step == step)
            #expect(state.position == index + 1)
            #expect(!state.completed)
            state.advance()
        }
        #expect(state.completed)
        state.reopen()
        #expect(state.step == .preferences)
        #expect(!state.completed)
    }

    @Test(arguments: [SetupStep.tools, .projects])
    func skippingRemovesAllNotesSteps(step: SetupStep) {
        var state = SetupState(step: step)
        state.skipNotes()
        #expect(state.steps == [.screen, .microphone, .notifications, .preferences])
        #expect(state.step == .preferences)
        #expect(state.position == 4)
        state.back()
        #expect(state.step == .notifications)
        state.advance()
        #expect(state.step == .preferences)
        state.advance()
        #expect(state.completed)
        state.reopen()
        #expect(state.step == .preferences)
        state.enableNotes()
        #expect(state.step == .tools)
        #expect(state.steps.count == 6)
    }

    @Test func checkpointRoundTripAndRestart() throws {
        var state = SetupState(step: .screen, includesNotes: false)
        state.requireRestart(true)
        let data = try JSONEncoder().encode(state)
        let resumed = try JSONDecoder().decode(SetupState.self, from: data)
        #expect(resumed == state)
        #expect(resumed.restartRequired)
        #expect(!resumed.includesNotes)
    }

    @Test(arguments: ["welcome": SetupStep.screen, "model": .tools, "skill": .projects, "finish": .preferences])
    func migratesRemovedSteps(saved: String, current: SetupStep) throws {
        let data = Data("""
        {"step":"\(saved)","includesNotes":true,"completed":false,"restartRequired":false,"grants":["screenRecording"]}
        """.utf8)
        let state = try JSONDecoder().decode(SetupState.self, from: data)
        #expect(state.step == current)
        #expect(!state.completed)
        let updated = try JSONEncoder().encode(state)
        let roundTrip = try JSONDecoder().decode(SetupState.self, from: updated)
        #expect(roundTrip == state)
    }
}

@MainActor
@Test(arguments: SetupStep.allCases)
func setupWindowKeepsItsMinimumAndIdealSize(step: SetupStep) {
    let view = SetupView(model: SetupModel(state: SetupState(step: step)), settings: MockData.settings(),
                         onAction: ActionSink { _ in })
    let host = NSHostingController(rootView: view)
    host.sizingOptions = [.preferredContentSize]
    host.view.layoutSubtreeIfNeeded()
    #expect(host.sizeThatFits(in: .zero) == SetupView.minimumSize)
    #expect(host.preferredContentSize == SetupView.idealSize)
}

@MainActor
@Test func notesSetupAcceptsOnlyTheSignedInEngine() {
    let model = SetupModel(state: SetupState())
    let settings = SettingsModel(projects: [], accountChoices: [nil], defaultSaveFolder: "/tmp/demo", quarantineDays: 7)
    settings.codexAccountChoices = [nil]
    model.tools = [.whisper: .ready, .python: .ready, .claude: .missing, .account: .missing,
                   .codex: .ready, .codexAccount: .ready]
    model.codexAccountChecks[""] = .ready
    #expect(model.toolsReady(in: settings))
    model.codexAccountChecks[""] = .missing
    #expect(!model.toolsReady(in: settings))
    settings.accountChoices.append("~/.claude-demo")
    #expect(!model.toolsReady(in: settings))
    model.tools[.claude] = .ready
    #expect(model.toolsReady(in: settings))
    settings.accountChoices = [nil]
    model.accountChecks[""] = .ready
    #expect(model.toolsReady(in: settings))
    model.tools[.python] = .missing
    #expect(!model.toolsReady(in: settings))
}

@MainActor
@Test func sharedProjectAccountsHaveOneLoginBlockOnlyWhileTheyNeedAttention() {
    let model = SetupModel(state: SetupState(step: .projects))
    let shared = "~/.claude-demo"
    let projects = [
        ProjectSetting(name: "Esempio", path: "/tmp/progetto-esempio", accountConfigDir: shared),
        ProjectSetting(name: "Orbit", path: "/tmp/orbit-app", accountConfigDir: shared),
        ProjectSetting(name: "Demo", path: "/tmp/demo", accountConfigDir: nil, engine: .codex)
    ]
    model.accountChecks[shared] = .missing
    model.codexAccountChecks[""] = .ready
    #expect(model.projectAccountsNeedingAttention(projects) == [.init(engine: .claude, directory: shared)])
    model.accountChecks[shared] = .ready
    #expect(model.projectAccountsNeedingAttention(projects).isEmpty)
}
