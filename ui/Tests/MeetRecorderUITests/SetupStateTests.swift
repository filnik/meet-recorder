import Foundation
import MeetRecorderUI
import Testing

struct SetupStateTests {
    @Test func completeOrder() {
        let expected: [SetupStep] = [.welcome, .screen, .microphone, .notifications, .tools,
                                     .model, .skill, .projects, .preferences, .finish]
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
        #expect(state.step == .welcome)
        #expect(!state.completed)
    }

    @Test(arguments: [SetupStep.tools, .model, .skill, .projects])
    func skippingRemovesAllNotesSteps(step: SetupStep) {
        var state = SetupState(step: step)
        state.skipNotes()
        #expect(state.steps == [.welcome, .screen, .microphone, .notifications, .preferences, .finish])
        #expect(state.step == .preferences)
        #expect(state.position == 5)
        state.back()
        #expect(state.step == .notifications)
        state.advance()
        #expect(state.step == .preferences)
    }

    @Test func checkpointRoundTripAndRestart() throws {
        var state = SetupState(step: .screen, includesNotes: false)
        state.requireRestart(true)
        let data = try JSONEncoder().encode(state)
        var resumed = try JSONDecoder().decode(SetupState.self, from: data)
        #expect(resumed == state)
        #expect(resumed.step == .screen)
        #expect(resumed.restartRequired)
        let observed1 = resumed.observe([.screenRecording: .granted])
        #expect(!observed1)
        #expect(!resumed.restartRequired)
        #expect(!resumed.includesNotes)
    }

    @Test func onlyPreviouslyGrantedPermissionsReopenSetup() throws {
        var state = SetupState(step: .finish, includesNotes: false)
        state.advance()
        let observed2 = state.observe([.screenRecording: .granted, .microphone: .denied, .notifications: .granted])
        #expect(!observed2)
        let data = try JSONEncoder().encode(state)
        var resumed = try JSONDecoder().decode(SetupState.self, from: data)
        let observed3 = resumed.observe([.microphone: .denied])
        #expect(!observed3)
        #expect(resumed.completed)
        let observed4 = resumed.observe([.notifications: .denied])
        #expect(observed4)
        #expect(resumed.step == .notifications)
        #expect(!resumed.completed)
        let observed5 = resumed.observe([.notifications: .denied])
        #expect(!observed5)
        #expect(!resumed.includesNotes)
        let observed6 = resumed.observe([.screenRecording: .notDetermined])
        #expect(observed6)
        #expect(resumed.step == .screen)
    }
}
